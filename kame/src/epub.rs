use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::Read;
use std::path::Path;

pub const MAX_EPUB_ENTRIES: usize = 50_000;
pub const MAX_EPUB_ITEM_BYTES: u64 = 100 * 1024 * 1024;
const MAX_XML_BYTES: u64 = 16 * 1024 * 1024;

#[derive(Debug, Clone)]
pub enum EpubPageSource {
    Image(String),
    Text(String),
}

#[derive(Debug, Clone)]
pub struct EpubPage {
    pub name: String,
    pub kind: String,
    pub source: EpubPageSource,
}

fn is_supported_image_ext(path: &str) -> bool {
    let ext = Path::new(path)
        .extension()
        .unwrap_or_default()
        .to_string_lossy()
        .to_lowercase();
    matches!(ext.as_str(), "jpg" | "jpeg" | "png" | "webp" | "gif" | "bmp")
}

fn is_html_path_or_mime(path: &str, media_type: &str) -> bool {
    let mt = media_type.to_lowercase();
    if mt.contains("html") || mt == "application/xml" || mt == "text/xml" {
        return true;
    }
    let ext = Path::new(path)
        .extension()
        .unwrap_or_default()
        .to_string_lossy()
        .to_lowercase();
    matches!(ext.as_str(), "xhtml" | "html" | "htm" | "xml")
}

fn normalize_zip_path(raw: &str) -> String {
    let clean = raw.replace('\\', "/");
    let mut parts: Vec<&str> = Vec::new();
    for seg in clean.split('/') {
        match seg {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            s => parts.push(s),
        }
    }
    parts.join("/")
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(hi), Some(lo)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2])) {
                out.push((hi << 4) | lo);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn resolve_href(base_dir: &str, href: &str) -> String {
    let without_frag = href.split('#').next().unwrap_or("");
    let without_query = without_frag.split('?').next().unwrap_or("");
    let decoded = percent_decode(without_query.trim());
    if decoded.starts_with('/') {
        normalize_zip_path(&decoded)
    } else if base_dir.is_empty() {
        normalize_zip_path(&decoded)
    } else {
        normalize_zip_path(&format!("{base_dir}/{decoded}"))
    }
}

fn parent_dir(path: &str) -> &str {
    match path.rfind('/') {
        Some(idx) => &path[..idx],
        None => "",
    }
}

fn file_stem_label(path: &str) -> String {
    Path::new(path)
        .file_stem()
        .unwrap_or_default()
        .to_string_lossy()
        .into_owned()
}

fn decode_bytes(data: &[u8]) -> String {
    let s = if data.starts_with(&[0xff, 0xfe]) {
        encoding_rs::UTF_16LE.decode(data).0.into_owned()
    } else if data.starts_with(&[0xfe, 0xff]) {
        encoding_rs::UTF_16BE.decode(data).0.into_owned()
    } else {
        String::from_utf8(data.to_vec())
            .unwrap_or_else(|_| encoding_rs::EUC_KR.decode(data).0.into_owned())
    };
    s.trim_start_matches('\u{feff}').to_string()
}

pub fn decode_html_entities(input: &str) -> String {
    if !input.contains('&') {
        return input.to_string();
    }
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        let after = &rest[amp + 1..];
        if let Some(semi) = after.find(';') {
            let entity = &after[..semi];
            if entity.len() <= 16 && !entity.contains(char::is_whitespace) {
                if let Some(decoded) = resolve_entity(entity) {
                    out.push_str(&decoded);
                    rest = &after[semi + 1..];
                    continue;
                }
            }
        }
        out.push('&');
        rest = after;
    }
    out.push_str(rest);
    out
}

fn resolve_entity(entity: &str) -> Option<String> {
    if let Some(num) = entity.strip_prefix('#') {
        let code = if let Some(hex) = num.strip_prefix('x').or_else(|| num.strip_prefix('X')) {
            u32::from_str_radix(hex, 16).ok()?
        } else {
            num.parse::<u32>().ok()?
        };
        return char::from_u32(code).map(|c| c.to_string());
    }
    let s = match entity {
        "amp" => "&",
        "lt" => "<",
        "gt" => ">",
        "quot" => "\"",
        "apos" => "'",
        "nbsp" => " ",
        "ensp" => " ",
        "emsp" => " ",
        "thinsp" => " ",
        "mdash" => "—",
        "ndash" => "–",
        "hellip" => "…",
        "lsquo" => "‘",
        "rsquo" => "’",
        "ldquo" => "“",
        "rdquo" => "”",
        "middot" => "·",
        "bull" => "•",
        "copy" => "©",
        "times" => "×",
        _ => return None,
    };
    Some(s.to_string())
}

#[derive(Debug)]
struct TagToken {
    name: String,
    closing: bool,
    self_closing: bool,
    attrs: HashMap<String, String>,
}

fn strip_namespace(name: &str) -> &str {
    name.rsplit(':').next().unwrap_or(name)
}

fn parse_tag(raw: &str) -> Option<TagToken> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.starts_with('!')
        || trimmed.starts_with('?')
    {
        return None;
    }
    let (closing, rest) = if let Some(r) = trimmed.strip_prefix('/') {
        (true, r.trim_start())
    } else {
        (false, trimmed)
    };
    let (self_closing, rest) = if !closing && rest.ends_with('/') {
        (true, rest[..rest.len() - 1].trim_end())
    } else {
        (false, rest)
    };
    let mut end_name = 0;
    for (idx, ch) in rest.char_indices() {
        if ch.is_ascii_whitespace() || ch == '/' {
            break;
        }
        end_name = idx + ch.len_utf8();
    }
    if end_name == 0 {
        return None;
    }
    let raw_name = &rest[..end_name];
    let name = strip_namespace(raw_name).to_ascii_lowercase();
    let mut attrs = HashMap::new();
    if !closing && end_name < rest.len() {
        parse_attrs(&rest[end_name..], &mut attrs);
    }
    Some(TagToken {
        name,
        closing,
        self_closing,
        attrs,
    })
}

fn parse_attrs(mut s: &str, out: &mut HashMap<String, String>) {
    loop {
        s = s.trim_start();
        if s.is_empty() {
            break;
        }
        let mut key_end = 0;
        for (idx, ch) in s.char_indices() {
            if ch == '=' || ch.is_ascii_whitespace() {
                break;
            }
            key_end = idx + ch.len_utf8();
        }
        if key_end == 0 {
            break;
        }
        let key_raw = s[..key_end].to_ascii_lowercase();
        let key_short = strip_namespace(&key_raw).to_string();
        s = s[key_end..].trim_start();
        if !s.starts_with('=') {
            continue;
        }
        s = s[1..].trim_start();
        let (val, next) = if let Some(first) = s.chars().next() {
            if first == '"' || first == '\'' {
                let rest = &s[1..];
                if let Some(close) = rest.find(first) {
                    (&rest[..close], &rest[close + 1..])
                } else {
                    (rest, "")
                }
            } else {
                let end = s
                    .find(|c: char| c.is_ascii_whitespace())
                    .unwrap_or(s.len());
                (&s[..end], &s[end..])
            }
        } else {
            ("", "")
        };
        let decoded = decode_html_entities(val);
        out.insert(key_raw, decoded.clone());
        out.entry(key_short).or_insert(decoded);
        s = next;
    }
}

enum XmlPiece<'a> {
    Text(&'a str),
    Tag(&'a str),
}

fn tokenize_xml(input: &str) -> Vec<XmlPiece<'_>> {
    let mut out = Vec::new();
    let bytes = input.as_bytes();
    let mut i = 0;
    let mut text_start = 0;
    while i < bytes.len() {
        if bytes[i] == b'<' {
            if i > text_start {
                out.push(XmlPiece::Text(&input[text_start..i]));
            }
            if input[i..].starts_with("<!--") {
                if let Some(end) = input[i + 4..].find("-->") {
                    i = i + 4 + end + 3;
                } else {
                    i = bytes.len();
                }
                text_start = i;
                continue;
            }
            if input[i..].starts_with("<![CDATA[") {
                if let Some(end) = input[i + 9..].find("]]>") {
                    out.push(XmlPiece::Text(&input[i + 9..i + 9 + end]));
                    i = i + 9 + end + 3;
                } else {
                    out.push(XmlPiece::Text(&input[i + 9..]));
                    i = bytes.len();
                }
                text_start = i;
                continue;
            }
            let mut j = i + 1;
            let mut quote: Option<u8> = None;
            while j < bytes.len() {
                let b = bytes[j];
                if let Some(q) = quote {
                    if b == q {
                        quote = None;
                    }
                } else if b == b'"' || b == b'\'' {
                    quote = Some(b);
                } else if b == b'>' {
                    break;
                }
                j += 1;
            }
            if j < bytes.len() {
                out.push(XmlPiece::Tag(&input[i + 1..j]));
                i = j + 1;
                text_start = i;
            } else {
                break;
            }
        } else {
            i += 1;
        }
    }
    if text_start < input.len() {
        out.push(XmlPiece::Text(&input[text_start..]));
    }
    out
}

struct ZipIndex {
    exact: HashSet<String>,
    lower: HashMap<String, String>,
    all_names: Vec<String>,
}

impl ZipIndex {
    fn from_archive(z: &mut zip::ZipArchive<File>) -> Result<Self, String> {
        if z.len() > MAX_EPUB_ENTRIES {
            return Err("EPUB 파일의 항목이 너무 많습니다".into());
        }
        let mut exact = HashSet::with_capacity(z.len());
        let mut lower = HashMap::with_capacity(z.len());
        let mut all_names = Vec::with_capacity(z.len());
        for i in 0..z.len() {
            let f = z.by_index(i).map_err(|e| e.to_string())?;
            if f.is_dir() {
                continue;
            }
            let name = f.name().to_string();
            let norm = normalize_zip_path(&name);
            exact.insert(name.clone());
            lower.entry(norm.to_lowercase()).or_insert_with(|| name.clone());
            all_names.push(name);
        }
        Ok(Self {
            exact,
            lower,
            all_names,
        })
    }

    fn resolve(&self, normalized_or_raw: &str) -> Option<String> {
        if self.exact.contains(normalized_or_raw) {
            return Some(normalized_or_raw.to_string());
        }
        let norm = normalize_zip_path(normalized_or_raw);
        if self.exact.contains(&norm) {
            return Some(norm);
        }
        self.lower.get(&norm.to_lowercase()).cloned()
    }
}

fn read_zip_text(z: &mut zip::ZipArchive<File>, name: &str) -> Result<String, String> {
    let f = z.by_name(name).map_err(|e| e.to_string())?;
    if f.size() > MAX_XML_BYTES {
        return Err("EPUB 내부 문서 크기가 너무 큽니다".into());
    }
    let mut v = Vec::new();
    f.take(MAX_XML_BYTES + 1)
        .read_to_end(&mut v)
        .map_err(|e| e.to_string())?;
    if v.len() as u64 > MAX_XML_BYTES {
        return Err("EPUB 내부 문서 크기 제한 초과".into());
    }
    Ok(decode_bytes(&v))
}

pub fn read_zip_bytes(z: &mut zip::ZipArchive<File>, name: &str) -> Result<Vec<u8>, String> {
    let f = z.by_name(name).map_err(|e| e.to_string())?;
    if f.size() > MAX_EPUB_ITEM_BYTES {
        return Err("페이지 크기가 100MB를 초과합니다".into());
    }
    let mut v = Vec::new();
    f.take(MAX_EPUB_ITEM_BYTES + 1)
        .read_to_end(&mut v)
        .map_err(|e| e.to_string())?;
    if v.len() as u64 > MAX_EPUB_ITEM_BYTES {
        return Err("페이지 크기 제한 초과".into());
    }
    Ok(v)
}

fn has_content_drm(xml: &str) -> bool {
    let mut in_encrypted_data = false;
    let mut current_alg_is_font_obfuscation = false;
    for piece in tokenize_xml(xml) {
        if let XmlPiece::Tag(raw) = piece {
            let Some(tag) = parse_tag(raw) else { continue };
            match tag.name.as_str() {
                "encrypteddata" if !tag.closing => {
                    in_encrypted_data = true;
                    current_alg_is_font_obfuscation = false;
                }
                "encrypteddata" if tag.closing => {
                    if in_encrypted_data && !current_alg_is_font_obfuscation {
                        return true;
                    }
                    in_encrypted_data = false;
                }
                "encryptionmethod" if in_encrypted_data && !tag.closing => {
                    if let Some(alg) = tag.attrs.get("algorithm") {
                        let a = alg.trim();
                        if a == "http://www.idpf.org/2008/embedding"
                            || a == "http://ns.adobe.com/pdf/enc#RC"
                        {
                            current_alg_is_font_obfuscation = true;
                        }
                    }
                }
                _ => {}
            }
        }
    }
    false
}

fn find_opf_path(z: &mut zip::ZipArchive<File>, idx: &ZipIndex) -> Option<String> {
    if let Some(container_name) = idx.resolve("META-INF/container.xml") {
        if let Ok(xml) = read_zip_text(z, &container_name) {
            for piece in tokenize_xml(&xml) {
                if let XmlPiece::Tag(raw) = piece {
                    if let Some(tag) = parse_tag(raw) {
                        if !tag.closing && tag.name == "rootfile" {
                            if let Some(fp) = tag.attrs.get("full-path") {
                                if let Some(resolved) = idx.resolve(&percent_decode(fp.trim())) {
                                    return Some(resolved);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    idx.all_names
        .iter()
        .find(|n| n.to_lowercase().ends_with(".opf"))
        .cloned()
}

struct ManifestItem {
    zip_path: String,
    media_type: String,
    properties: String,
}

struct OpfData {
    manifest: HashMap<String, ManifestItem>,
    spine: Vec<String>,
    spine_toc: Option<String>,
    meta_cover_id: Option<String>,
    guide_cover_path: Option<String>,
}

fn parse_opf(xml: &str, opf_dir: &str, idx: &ZipIndex) -> OpfData {
    let mut manifest = HashMap::new();
    let mut spine = Vec::new();
    let mut spine_toc = None;
    let mut meta_cover_id = None;
    let mut guide_cover_path = None;
    for piece in tokenize_xml(xml) {
        if let XmlPiece::Tag(raw) = piece {
            let Some(tag) = parse_tag(raw) else { continue };
            if tag.closing {
                continue;
            }
            match tag.name.as_str() {
                "item" => {
                    if let (Some(id), Some(href)) = (tag.attrs.get("id"), tag.attrs.get("href")) {
                        let resolved = resolve_href(opf_dir, href);
                        let zip_path = idx.resolve(&resolved).unwrap_or(resolved);
                        manifest.insert(
                            id.clone(),
                            ManifestItem {
                                zip_path,
                                media_type: tag
                                    .attrs
                                    .get("media-type")
                                    .cloned()
                                    .unwrap_or_default(),
                                properties: tag
                                    .attrs
                                    .get("properties")
                                    .cloned()
                                    .unwrap_or_default(),
                            },
                        );
                    }
                }
                "meta" => {
                    if tag
                        .attrs
                        .get("name")
                        .is_some_and(|n| n.eq_ignore_ascii_case("cover"))
                    {
                        if let Some(content) = tag.attrs.get("content") {
                            let c = content.trim();
                            if !c.is_empty() {
                                meta_cover_id = Some(c.to_string());
                            }
                        }
                    }
                }
                "spine" => {
                    if let Some(toc) = tag.attrs.get("toc") {
                        let t = toc.trim();
                        if !t.is_empty() {
                            spine_toc = Some(t.to_string());
                        }
                    }
                }
                "itemref" => {
                    if let Some(idref) = tag.attrs.get("idref") {
                        spine.push(idref.clone());
                    }
                }
                "reference" => {
                    if tag
                        .attrs
                        .get("type")
                        .is_some_and(|t| t.eq_ignore_ascii_case("cover"))
                    {
                        if let Some(href) = tag.attrs.get("href") {
                            let resolved = resolve_href(opf_dir, href);
                            if let Some(zp) = idx.resolve(&resolved) {
                                guide_cover_path = Some(zp);
                            }
                        }
                    }
                }
                _ => {}
            }
        }
    }
    OpfData {
        manifest,
        spine,
        spine_toc,
        meta_cover_id,
        guide_cover_path,
    }
}

fn parse_ncx_labels(xml: &str, ncx_dir: &str, idx: &ZipIndex) -> HashMap<String, String> {
    let mut labels = HashMap::new();
    let mut in_text = false;
    let mut current_label = String::new();
    let mut pending_label: Option<String> = None;
    for piece in tokenize_xml(xml) {
        match piece {
            XmlPiece::Tag(raw) => {
                let Some(tag) = parse_tag(raw) else { continue };
                match tag.name.as_str() {
                    "text" if !tag.closing && !tag.self_closing => {
                        in_text = true;
                        current_label.clear();
                    }
                    "text" if tag.closing => {
                        in_text = false;
                        let cleaned = clean_inline_text(&current_label);
                        if !cleaned.is_empty() {
                            pending_label = Some(cleaned);
                        }
                    }
                    "content" if !tag.closing => {
                        if let (Some(label), Some(src)) =
                            (pending_label.take(), tag.attrs.get("src"))
                        {
                            let resolved = resolve_href(ncx_dir, src);
                            let zp = idx.resolve(&resolved).unwrap_or(resolved);
                            labels.entry(zp).or_insert(label);
                        }
                    }
                    _ => {}
                }
            }
            XmlPiece::Text(t) if in_text => {
                current_label.push_str(&decode_html_entities(t));
            }
            _ => {}
        }
    }
    labels
}

fn parse_nav_labels(xml: &str, nav_dir: &str, idx: &ZipIndex) -> HashMap<String, String> {
    let mut labels = HashMap::new();
    let mut in_nav = false;
    let mut nav_depth = 0usize;
    let mut current_href: Option<String> = None;
    let mut current_label = String::new();
    for piece in tokenize_xml(xml) {
        match piece {
            XmlPiece::Tag(raw) => {
                let Some(tag) = parse_tag(raw) else { continue };
                match tag.name.as_str() {
                    "nav" if !tag.closing && !tag.self_closing => {
                        if !in_nav {
                            let is_toc = tag
                                .attrs
                                .get("type")
                                .or_else(|| tag.attrs.get("epub:type"))
                                .is_none_or(|t| t.to_lowercase().contains("toc"));
                            if is_toc {
                                in_nav = true;
                                nav_depth = 1;
                            }
                        } else {
                            nav_depth += 1;
                        }
                    }
                    "nav" if tag.closing && in_nav => {
                        nav_depth = nav_depth.saturating_sub(1);
                        if nav_depth == 0 {
                            in_nav = false;
                        }
                    }
                    "a" if in_nav && !tag.closing && !tag.self_closing => {
                        if let Some(href) = tag.attrs.get("href") {
                            current_href = Some(href.clone());
                            current_label.clear();
                        }
                    }
                    "a" if in_nav && tag.closing => {
                        if let Some(href) = current_href.take() {
                            let cleaned = clean_inline_text(&current_label);
                            if !cleaned.is_empty() {
                                let resolved = resolve_href(nav_dir, &href);
                                let zp = idx.resolve(&resolved).unwrap_or(resolved);
                                labels.entry(zp).or_insert(cleaned);
                            }
                        }
                    }
                    _ => {}
                }
            }
            XmlPiece::Text(t) if in_nav && current_href.is_some() => {
                current_label.push_str(&decode_html_entities(t));
            }
            _ => {}
        }
    }
    labels
}

fn clean_inline_text(input: &str) -> String {
    input.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn normalize_paragraph_text(raw: &str) -> String {
    let normalized = raw.replace("\r\n", "\n").replace('\r', "\n");
    let mut out_lines: Vec<String> = Vec::new();
    let mut blank_run = 0usize;
    for line in normalized.split('\n') {
        let mut collapsed = String::with_capacity(line.len());
        let mut prev_space = false;
        for ch in line.chars() {
            if ch == ' ' || ch == '\t' || ch == '\u{00a0}' || ch == '\u{3000}' {
                if !prev_space {
                    collapsed.push(' ');
                    prev_space = true;
                }
            } else {
                collapsed.push(ch);
                prev_space = false;
            }
        }
        let trimmed = collapsed.trim();
        if trimmed.is_empty() {
            if !out_lines.is_empty() && blank_run == 0 {
                out_lines.push(String::new());
                blank_run = 1;
            }
        } else {
            out_lines.push(trimmed.to_string());
            blank_run = 0;
        }
    }
    while out_lines.last().is_some_and(|l| l.is_empty()) {
        out_lines.pop();
    }
    out_lines.join("\n")
}

#[derive(Debug)]
enum HtmlSegment {
    Text(String),
    Image(String),
}

fn extract_xhtml_segments(
    xml: &str,
    xhtml_dir: &str,
    idx: &ZipIndex,
) -> (Option<String>, Vec<HtmlSegment>) {
    let pieces = tokenize_xml(xml);
    let has_body = pieces.iter().any(|p| match p {
        XmlPiece::Tag(raw) => parse_tag(raw).is_some_and(|t| !t.closing && t.name == "body"),
        _ => false,
    });
    let mut title_text = String::new();
    let mut in_title = false;
    let mut in_body = !has_body;
    let mut skip_depth = 0usize;
    let mut text_buf = String::new();
    let mut segments = Vec::new();

    let flush_text = |buf: &mut String, segs: &mut Vec<HtmlSegment>| {
        let cleaned = normalize_paragraph_text(buf);
        buf.clear();
        if !cleaned.is_empty() {
            segs.push(HtmlSegment::Text(cleaned));
        }
    };

    for piece in pieces {
        match piece {
            XmlPiece::Tag(raw) => {
                let Some(tag) = parse_tag(raw) else { continue };
                if tag.name == "title" {
                    if !tag.closing && !tag.self_closing {
                        in_title = true;
                        title_text.clear();
                    } else if tag.closing {
                        in_title = false;
                    }
                    continue;
                }
                if has_body && tag.name == "body" {
                    if !tag.closing && !tag.self_closing {
                        in_body = true;
                    } else if tag.closing {
                        in_body = false;
                    }
                    continue;
                }
                if !in_body {
                    continue;
                }
                if matches!(
                    tag.name.as_str(),
                    "head" | "script" | "style" | "rt" | "rp" | "noscript"
                ) {
                    if !tag.closing && !tag.self_closing {
                        skip_depth += 1;
                    } else if tag.closing {
                        skip_depth = skip_depth.saturating_sub(1);
                    }
                    continue;
                }
                if skip_depth > 0 {
                    continue;
                }
                match tag.name.as_str() {
                    "img" | "image" if !tag.closing => {
                        let raw_src = tag
                            .attrs
                            .get("src")
                            .or_else(|| tag.attrs.get("xlink:href"))
                            .or_else(|| tag.attrs.get("href"));
                        if let Some(src) = raw_src {
                            let resolved = resolve_href(xhtml_dir, src);
                            if let Some(zp) = idx.resolve(&resolved) {
                                if is_supported_image_ext(&zp) {
                                    flush_text(&mut text_buf, &mut segments);
                                    segments.push(HtmlSegment::Image(zp));
                                }
                            }
                        }
                    }
                    "br" if !tag.closing => text_buf.push('\n'),
                    "hr" if !tag.closing => text_buf.push_str("\n\n"),
                    "p" | "div" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "blockquote"
                    | "section" | "article" | "header" | "footer" | "pre" | "dt" | "dd" => {
                        text_buf.push_str("\n\n");
                    }
                    "li" | "tr" => {
                        text_buf.push('\n');
                    }
                    _ => {}
                }
            }
            XmlPiece::Text(t) => {
                if in_title {
                    title_text.push_str(&decode_html_entities(t));
                } else if in_body && skip_depth == 0 {
                    text_buf.push_str(&decode_html_entities(t));
                }
            }
        }
    }
    flush_text(&mut text_buf, &mut segments);
    let clean_title = clean_inline_text(&title_text);
    let title = if clean_title.is_empty() {
        None
    } else {
        Some(clean_title)
    };
    (title, segments)
}

pub fn parse_epub(path: &Path) -> Result<Vec<EpubPage>, String> {
    let f = File::open(path).map_err(|e| e.to_string())?;
    let mut z = zip::ZipArchive::new(f).map_err(|e| e.to_string())?;
    let idx = ZipIndex::from_archive(&mut z)?;

    if let Some(enc_name) = idx.resolve("META-INF/encryption.xml") {
        if let Ok(enc_xml) = read_zip_text(&mut z, &enc_name) {
            if has_content_drm(&enc_xml) {
                return Err("DRM으로 보호된 EPUB 파일은 지원하지 않습니다".into());
            }
        }
    }

    let mut pages = Vec::new();
    let mut emitted_cover: Option<String> = None;

    if let Some(opf_path) = find_opf_path(&mut z, &idx) {
        let opf_dir = parent_dir(&opf_path).to_string();
        let opf_xml = read_zip_text(&mut z, &opf_path)?;
        let opf = parse_opf(&opf_xml, &opf_dir, &idx);

        // Build TOC labels from EPUB 3 Nav or EPUB 2 NCX.
        let mut toc_labels: HashMap<String, String> = HashMap::new();
        if let Some(nav_item) = opf.manifest.values().find(|item| {
            item.properties
                .split_whitespace()
                .any(|p| p.eq_ignore_ascii_case("nav"))
        }) {
            if let Ok(nav_xml) = read_zip_text(&mut z, &nav_item.zip_path) {
                toc_labels = parse_nav_labels(&nav_xml, parent_dir(&nav_item.zip_path), &idx);
            }
        }
        if toc_labels.is_empty() {
            let ncx_item = opf
                .spine_toc
                .as_ref()
                .and_then(|id| opf.manifest.get(id))
                .or_else(|| {
                    opf.manifest.values().find(|item| {
                        item.media_type.eq_ignore_ascii_case("application/x-dtbncx+xml")
                            || item.zip_path.to_lowercase().ends_with(".ncx")
                    })
                });
            if let Some(ncx) = ncx_item {
                if let Ok(ncx_xml) = read_zip_text(&mut z, &ncx.zip_path) {
                    toc_labels = parse_ncx_labels(&ncx_xml, parent_dir(&ncx.zip_path), &idx);
                }
            }
        }

        // Detect cover image (EPUB 3 cover-image -> EPUB 2 meta cover -> guide cover).
        let cover_candidate = opf
            .manifest
            .values()
            .find(|item| {
                item.properties
                    .split_whitespace()
                    .any(|p| p.eq_ignore_ascii_case("cover-image"))
                    && is_supported_image_ext(&item.zip_path)
            })
            .map(|item| item.zip_path.clone())
            .or_else(|| {
                opf.meta_cover_id
                    .as_ref()
                    .and_then(|id| opf.manifest.get(id))
                    .filter(|item| is_supported_image_ext(&item.zip_path))
                    .map(|item| item.zip_path.clone())
            })
            .or_else(|| {
                opf.guide_cover_path
                    .as_ref()
                    .filter(|p| is_supported_image_ext(p))
                    .cloned()
            });

        if let Some(cover_path) = cover_candidate.and_then(|p| idx.resolve(&p)) {
            emitted_cover = Some(cover_path.clone());
            pages.push(EpubPage {
                name: "표지".into(),
                kind: "image".into(),
                source: EpubPageSource::Image(cover_path),
            });
        }

        for (spine_idx, idref) in opf.spine.iter().enumerate() {
            let Some(item) = opf.manifest.get(idref) else {
                continue;
            };
            let Some(zip_path) = idx.resolve(&item.zip_path) else {
                continue;
            };
            if is_supported_image_ext(&zip_path) {
                if spine_idx == 0 && emitted_cover.as_deref() == Some(zip_path.as_str()) {
                    continue;
                }
                let label = toc_labels
                    .get(&zip_path)
                    .cloned()
                    .unwrap_or_else(|| file_stem_label(&zip_path));
                pages.push(EpubPage {
                    name: label,
                    kind: "image".into(),
                    source: EpubPageSource::Image(zip_path),
                });
                continue;
            }
            if !is_html_path_or_mime(&zip_path, &item.media_type) {
                continue;
            }
            let Ok(xml) = read_zip_text(&mut z, &zip_path) else {
                continue;
            };
            let (doc_title, segments) = extract_xhtml_segments(&xml, parent_dir(&zip_path), &idx);
            if segments.is_empty() {
                continue;
            }
            // Avoid duplicating the cover image when spine[0] is a cover wrapper XHTML.
            if spine_idx == 0 && segments.len() == 1 {
                if let HtmlSegment::Image(img) = &segments[0] {
                    if emitted_cover.as_deref() == Some(img.as_str()) {
                        continue;
                    }
                }
            }
            let base_label = toc_labels
                .get(&zip_path)
                .cloned()
                .or(doc_title)
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| file_stem_label(&zip_path));
            let text_count = segments
                .iter()
                .filter(|s| matches!(s, HtmlSegment::Text(_)))
                .count();
            let img_count = segments
                .iter()
                .filter(|s| matches!(s, HtmlSegment::Image(_)))
                .count();
            let mut text_part = 0usize;
            let mut img_part = 0usize;
            for seg in segments {
                match seg {
                    HtmlSegment::Text(content) => {
                        text_part += 1;
                        let name = if text_count <= 1 {
                            base_label.clone()
                        } else {
                            format!("{base_label} ({text_part})")
                        };
                        pages.push(EpubPage {
                            name,
                            kind: "text".into(),
                            source: EpubPageSource::Text(content),
                        });
                    }
                    HtmlSegment::Image(img_path) => {
                        img_part += 1;
                        let name = if text_count == 0 && img_count == 1 {
                            base_label.clone()
                        } else if img_count == 1 {
                            format!("{base_label} · 삽화")
                        } else {
                            format!("{base_label} · 삽화 {img_part}")
                        };
                        pages.push(EpubPage {
                            name,
                            kind: "image".into(),
                            source: EpubPageSource::Image(img_path),
                        });
                    }
                }
            }
        }
    }

    // Fallback for malformed EPUBs without a valid OPF spine.
    if pages.is_empty() {
        let mut html_files: Vec<String> = idx
            .all_names
            .iter()
            .filter(|n| {
                !n.starts_with("__MACOSX/")
                    && !Path::new(n)
                        .file_name()
                        .is_some_and(|f| f.to_string_lossy().starts_with('.'))
                    && is_html_path_or_mime(n, "")
                    && !n.to_lowercase().ends_with(".xml")
            })
            .cloned()
            .collect();
        html_files.sort_by(|a, b| natord::compare(a, b));
        for html_path in html_files {
            if let Ok(xml) = read_zip_text(&mut z, &html_path) {
                let (doc_title, segments) =
                    extract_xhtml_segments(&xml, parent_dir(&html_path), &idx);
                let base_label = doc_title.unwrap_or_else(|| file_stem_label(&html_path));
                for seg in segments {
                    match seg {
                        HtmlSegment::Text(content) => pages.push(EpubPage {
                            name: base_label.clone(),
                            kind: "text".into(),
                            source: EpubPageSource::Text(content),
                        }),
                        HtmlSegment::Image(img_path) => pages.push(EpubPage {
                            name: base_label.clone(),
                            kind: "image".into(),
                            source: EpubPageSource::Image(img_path),
                        }),
                    }
                }
            }
        }
    }

    if pages.is_empty() {
        let mut imgs: Vec<String> = idx
            .all_names
            .iter()
            .filter(|n| !n.starts_with("__MACOSX/") && is_supported_image_ext(n))
            .cloned()
            .collect();
        imgs.sort_by(|a, b| natord::compare(a, b));
        for img_path in imgs {
            pages.push(EpubPage {
                name: file_stem_label(&img_path),
                kind: "image".into(),
                source: EpubPageSource::Image(img_path),
            });
        }
    }

    if pages.is_empty() {
        return Err("EPUB에서 읽을 수 있는 페이지를 찾을 수 없습니다".into());
    }
    Ok(pages)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use tempfile::NamedTempFile;

    fn make_epub(entries: &[(&str, &[u8])]) -> NamedTempFile {
        let tmp = NamedTempFile::new().unwrap();
        let mut z = zip::ZipWriter::new(tmp.reopen().unwrap());
        let opts = zip::write::SimpleFileOptions::default();
        for (name, bytes) in entries {
            z.start_file(*name, opts).unwrap();
            z.write_all(bytes).unwrap();
        }
        z.finish().unwrap();
        tmp
    }

    #[test]
    fn parses_epub3_cover_nav_korean_text_ruby_and_inline_illustration() {
        let png = b"\x89PNG\r\n\x1a\nfake";
        let epub = make_epub(&[
            ("mimetype", b"application/epub+zip"),
            (
                "META-INF/container.xml",
                br#"<?xml version="1.0"?>
                <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
                  <rootfiles>
                    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
                  </rootfiles>
                </container>"#,
            ),
            (
                "OEBPS/content.opf",
                br#"<?xml version="1.0" encoding="utf-8"?>
                <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
                  <manifest>
                    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
                    <item id="cover-img" href="Images/cover.png" media-type="image/png" properties="cover-image"/>
                    <item id="ill" href="Images/%EC%82%BD%ED%99%94.png" media-type="image/png"/>
                    <item id="cover-page" href="Text/cover.xhtml" media-type="application/xhtml+xml"/>
                    <item id="ch1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
                  </manifest>
                  <spine>
                    <itemref idref="cover-page"/>
                    <itemref idref="ch1"/>
                  </spine>
                </package>"#,
            ),
            (
                "OEBPS/nav.xhtml",
                "<?xml version=\"1.0\" encoding=\"utf-8\"?><html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><body><nav epub:type=\"toc\"><ol><li><a href=\"Text/ch1.xhtml\">제1장 시작</a></li></ol></nav></body></html>".as_bytes(),
            ),
            (
                "OEBPS/Text/cover.xhtml",
                br#"<html><body><svg><image xlink:href="../Images/cover.png"/></svg></body></html>"#,
            ),
            (
                "OEBPS/Text/ch1.xhtml",
                "<html><head><title>Ch1</title><style>p{color:red}</style></head><body><h1>제1장</h1><p>안녕 &amp; <ruby>漢字<rt>かんじ</rt></ruby>&#33;</p><img src=\"../Images/%EC%82%BD%ED%99%94.png\"/><p>삽화 뒤 문단&hellip;</p></body></html>".as_bytes(),
            ),
            ("OEBPS/Images/cover.png", png),
            ("OEBPS/Images/삽화.png", png),
        ]);

        let pages = parse_epub(epub.path()).unwrap();
        // Cover is NOT duplicated from cover.xhtml; ch1 splits into text -> illustration -> text.
        assert_eq!(pages.len(), 4);
        assert_eq!(pages[0].name, "표지");
        assert_eq!(pages[0].kind, "image");
        assert_eq!(pages[1].name, "제1장 시작 (1)");
        assert_eq!(pages[1].kind, "text");
        match &pages[1].source {
            EpubPageSource::Text(t) => {
                assert!(t.contains("제1장"));
                assert!(t.contains("안녕 & 漢字!"));
                assert!(!t.contains("かんじ"));
                assert!(!t.contains("color:red"));
            }
            _ => panic!("expected text"),
        }
        assert_eq!(pages[2].name, "제1장 시작 · 삽화");
        assert_eq!(pages[2].kind, "image");
        assert_eq!(pages[3].name, "제1장 시작 (2)");
        match &pages[3].source {
            EpubPageSource::Text(t) => assert_eq!(t, "삽화 뒤 문단…"),
            _ => panic!("expected text"),
        }
    }

    #[test]
    fn rejects_drm_epub_but_allows_font_obfuscation() {
        let drm = make_epub(&[
            (
                "META-INF/encryption.xml",
                br#"<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/></EncryptedData></encryption>"#,
            ),
            ("ch1.xhtml", b"<html><body><p>hi</p></body></html>"),
        ]);
        let err = parse_epub(drm.path()).unwrap_err();
        assert!(err.contains("DRM"));

        let font_obf = make_epub(&[
            (
                "META-INF/encryption.xml",
                br#"<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/></EncryptedData></encryption>"#,
            ),
            ("ch1.xhtml", b"<html><body><p>ok</p></body></html>"),
        ]);
        let pages = parse_epub(font_obf.path()).unwrap();
        assert_eq!(pages.len(), 1);
    }
}
