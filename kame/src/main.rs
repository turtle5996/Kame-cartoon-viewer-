mod epub;

use argon2::{
    password_hash::{PasswordHash, SaltString},
    Argon2, PasswordHasher, PasswordVerifier,
};
use axum::{
    extract::{Path, State},
    http::{header, HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::{delete, get, post, put},
    Json, Router,
};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeSet, HashMap, HashSet},
    io::Read,
    path::{Path as FsPath, PathBuf},
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, Mutex, RwLock,
    },
    time::{SystemTime, UNIX_EPOCH},
};
use tower_http::services::ServeDir;
#[derive(Clone)]
struct App {
    db: Arc<Mutex<Connection>>,
    roots: Arc<RwLock<Vec<PathBuf>>>,
    mounts: Arc<Vec<PathBuf>>,
    data: PathBuf,
    secure: bool,
    smb_lock: Arc<tokio::sync::Mutex<()>>,
}
type ApiResult<T> = Result<T, ApiError>;
#[derive(Debug)]
struct ApiError(StatusCode, String);
impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.0, Json(json!({"error":self.1}))).into_response()
    }
}
fn err(s: impl ToString) -> ApiError {
    ApiError(StatusCode::BAD_REQUEST, s.to_string())
}
impl From<rusqlite::Error> for ApiError {
    fn from(e: rusqlite::Error) -> Self {
        eprintln!("database: {e}");
        err("데이터 저장 중 오류가 발생했습니다")
    }
}
fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs() as i64
}
fn digest(b: &[u8]) -> String {
    hex::encode(Sha256::digest(b))
}
fn hash_password(p: &str) -> ApiResult<String> {
    if p.chars().count() < 10 {
        return Err(err("비밀번호는 10자 이상이어야 합니다"));
    }
    let salt = SaltString::encode_b64(uuid::Uuid::new_v4().as_bytes()).unwrap();
    Ok(Argon2::default()
        .hash_password(p.as_bytes(), &salt)
        .map_err(err)?
        .to_string())
}
#[derive(Serialize, Clone)]
struct User {
    id: i64,
    username: String,
    admin: bool,
}
fn user(a: &App, h: &HeaderMap) -> ApiResult<User> {
    let token = h
        .get(header::COOKIE)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| {
            v.split(';')
                .find_map(|c| c.trim().strip_prefix("kame_session="))
        })
        .ok_or(ApiError(
            StatusCode::UNAUTHORIZED,
            "로그인이 필요합니다".into(),
        ))?;
    a.db.lock().unwrap().query_row("SELECT u.id,u.username,u.admin FROM users u JOIN sessions s ON u.id=s.user_id WHERE s.token=? AND s.expires>? AND u.active=1",params![digest(token.as_bytes()),now()],|r|Ok(User{id:r.get(0)?,username:r.get(1)?,admin:r.get(2)?})).optional()?.ok_or(ApiError(StatusCode::UNAUTHORIZED,"다시 로그인해 주세요".into()))
}
fn admin(a: &App, h: &HeaderMap) -> ApiResult<User> {
    let u = user(a, h)?;
    if !u.admin {
        return Err(ApiError(
            StatusCode::FORBIDDEN,
            "관리자 권한이 필요합니다".into(),
        ));
    }
    Ok(u)
}
fn initialize(db: &Connection) -> rusqlite::Result<()> {
    db.execute_batch("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; CREATE TABLE IF NOT EXISTS users(id INTEGER PRIMARY KEY,username TEXT UNIQUE NOT NULL,password TEXT NOT NULL,admin INTEGER NOT NULL DEFAULT 0,active INTEGER NOT NULL DEFAULT 1); CREATE TABLE IF NOT EXISTS sessions(token TEXT PRIMARY KEY,user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,expires INTEGER NOT NULL); CREATE TABLE IF NOT EXISTS books(id TEXT PRIMARY KEY,title TEXT NOT NULL,path TEXT NOT NULL,kind TEXT NOT NULL,available INTEGER NOT NULL DEFAULT 1,cover INTEGER DEFAULT 0); CREATE TABLE IF NOT EXISTS progress(user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,book_id TEXT NOT NULL REFERENCES books(id),position TEXT NOT NULL DEFAULT '{}',fraction REAL DEFAULT 0,finished INTEGER DEFAULT 0,updated INTEGER NOT NULL,PRIMARY KEY(user_id,book_id)); CREATE TABLE IF NOT EXISTS settings(user_id INTEGER PRIMARY KEY REFERENCES users(id),value TEXT NOT NULL); CREATE TABLE IF NOT EXISTS libraries(path TEXT PRIMARY KEY,name TEXT NOT NULL); CREATE TABLE IF NOT EXISTS smb_libraries(id TEXT PRIMARY KEY,path TEXT NOT NULL,host TEXT NOT NULL,port INTEGER NOT NULL,share TEXT NOT NULL,subpath TEXT NOT NULL); CREATE TABLE IF NOT EXISTS attempts(username TEXT PRIMARY KEY,count INTEGER NOT NULL,until INTEGER NOT NULL); CREATE TABLE IF NOT EXISTS scan_cache(path TEXT PRIMARY KEY,kind TEXT NOT NULL,size INTEGER NOT NULL,mtime TEXT NOT NULL,id TEXT NOT NULL); PRAGMA user_version=1;")
}
#[derive(Deserialize)]
struct Credentials {
    username: String,
    password: String,
    #[serde(default)]
    remember: bool,
}
async fn status(State(a): State<App>) -> ApiResult<Json<Value>> {
    let n: i64 =
        a.db.lock()
            .unwrap()
            .query_row("SELECT count(*) FROM users", [], |r| r.get(0))?;
    Ok(Json(json!({"setup_required":n==0})))
}
async fn setup(State(a): State<App>, Json(c): Json<Credentials>) -> ApiResult<Json<Value>> {
    if c.username.trim().is_empty() || c.username.len() > 80 {
        return Err(err("아이디를 확인해 주세요"));
    }
    let hash = hash_password(&c.password)?;
    let mut db = a.db.lock().unwrap();
    let tx = db.transaction()?;
    let n: i64 = tx.query_row("SELECT count(*) FROM users", [], |r| r.get(0))?;
    if n != 0 {
        return Err(err("관리자가 이미 설정되었습니다"));
    }
    tx.execute(
        "INSERT INTO users(username,password,admin) VALUES(?,?,1)",
        params![c.username.trim(), hash],
    )?;
    tx.commit()?;
    Ok(Json(json!({"ok":true})))
}
async fn login(State(a): State<App>, Json(c): Json<Credentials>) -> ApiResult<Response> {
    let db = a.db.lock().unwrap();
    let attempts: Option<(i64, i64)> = db
        .query_row(
            "SELECT count,until FROM attempts WHERE username=?",
            [&c.username],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    if attempts.is_some_and(|(n, t)| n >= 8 && t > now()) {
        return Err(ApiError(
            StatusCode::TOO_MANY_REQUESTS,
            "잠시 후 다시 시도해 주세요".into(),
        ));
    }
    let row: Option<(i64, String)> = db
        .query_row(
            "SELECT id,password FROM users WHERE username=? AND active=1",
            [&c.username],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    let valid = row.as_ref().is_some_and(|(_, p)| {
        PasswordHash::new(p).ok().is_some_and(|h| {
            Argon2::default()
                .verify_password(c.password.as_bytes(), &h)
                .is_ok()
        })
    });
    if !valid {
        db.execute("INSERT INTO attempts VALUES(?,1,?) ON CONFLICT(username) DO UPDATE SET count=CASE WHEN until<? THEN 1 ELSE count+1 END,until=excluded.until",params![c.username,now()+300,now()])?;
        return Err(ApiError(
            StatusCode::UNAUTHORIZED,
            "아이디 또는 비밀번호를 확인해 주세요".into(),
        ));
    }
    db.execute("DELETE FROM attempts WHERE username=?", [&c.username])?;
    db.execute("DELETE FROM sessions WHERE expires<?", [now()])?;
    let token = format!(
        "{}{}",
        uuid::Uuid::new_v4().simple(),
        uuid::Uuid::new_v4().simple()
    );
    let age = if c.remember {
        60 * 60 * 24 * 30
    } else {
        60 * 60 * 24
    };
    db.execute(
        "INSERT INTO sessions VALUES(?,?,?)",
        params![digest(token.as_bytes()), row.unwrap().0, now() + age],
    )?;
    let cookie = format!(
        "kame_session={token}; HttpOnly; SameSite=Strict; Path=/{}{}",
        if c.remember {
            format!("; Max-Age={age}")
        } else {
            String::new()
        },
        if a.secure { "; Secure" } else { "" }
    );
    Ok(([(header::SET_COOKIE, cookie)], Json(json!({"ok":true}))).into_response())
}
async fn me(State(a): State<App>, h: HeaderMap) -> ApiResult<Json<User>> {
    Ok(Json(user(&a, &h)?))
}
async fn logout(State(a): State<App>, h: HeaderMap) -> ApiResult<Response> {
    if let Some(t) = h
        .get(header::COOKIE)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| {
            v.split(';')
                .find_map(|c| c.trim().strip_prefix("kame_session="))
        })
    {
        a.db.lock()
            .unwrap()
            .execute("DELETE FROM sessions WHERE token=?", [digest(t.as_bytes())])?;
    }
    Ok((
        [(
            header::SET_COOKIE,
            "kame_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0",
        )],
        Json(json!({"ok":true})),
    )
        .into_response())
}
async fn revoke(State(a): State<App>, h: HeaderMap) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    a.db.lock()
        .unwrap()
        .execute("DELETE FROM sessions WHERE user_id=?", [u.id])?;
    Ok(Json(json!({"ok":true})))
}
async fn users(State(a): State<App>, h: HeaderMap) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    let db = a.db.lock().unwrap();
    let mut s = db.prepare("SELECT id,username,admin,active FROM users ORDER BY id")?;
    let rows=s.query_map([],|r|Ok(json!({"id":r.get::<_,i64>(0)?,"username":r.get::<_,String>(1)?,"admin":r.get::<_,bool>(2)?,"active":r.get::<_,bool>(3)?})))?.collect::<Result<Vec<_>,_>>()?;
    Ok(Json(json!(rows)))
}
async fn create_user(
    State(a): State<App>,
    h: HeaderMap,
    Json(c): Json<Credentials>,
) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    if c.username.trim().is_empty() || c.username.len() > 80 {
        return Err(err("아이디를 확인해 주세요"));
    }
    let hash = hash_password(&c.password)?;
    a.db.lock()
        .unwrap()
        .execute(
            "INSERT INTO users(username,password) VALUES(?,?)",
            params![c.username.trim(), hash],
        )
        .map_err(|_| err("이미 사용 중인 아이디입니다"))?;
    Ok(Json(json!({"ok":true})))
}
async fn update_user(
    State(a): State<App>,
    h: HeaderMap,
    Path(id): Path<i64>,
    Json(v): Json<Value>,
) -> ApiResult<Json<Value>> {
    let u = admin(&a, &h)?;
    let db = a.db.lock().unwrap();
    if let Some(active) = v["active"].as_bool() {
        if id == u.id && !active {
            return Err(err("자신의 관리자 계정은 중지할 수 없습니다"));
        }
        db.execute("UPDATE users SET active=? WHERE id=?", params![active, id])?;
    }
    if let Some(p) = v["password"].as_str() {
        let hash = hash_password(p)?;
        db.execute("UPDATE users SET password=? WHERE id=?", params![hash, id])?;
    }
    db.execute("DELETE FROM sessions WHERE user_id=?", [id])?;
    Ok(Json(json!({"ok":true})))
}
async fn password(
    State(a): State<App>,
    h: HeaderMap,
    Json(v): Json<Value>,
) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    let hash = hash_password(v["password"].as_str().unwrap_or(""))?;
    let db = a.db.lock().unwrap();
    let old: String = db.query_row("SELECT password FROM users WHERE id=?", [u.id], |r| {
        r.get(0)
    })?;
    if Argon2::default()
        .verify_password(
            v["current"].as_str().unwrap_or("").as_bytes(),
            &PasswordHash::new(&old).map_err(err)?,
        )
        .is_err()
    {
        return Err(err("현재 비밀번호가 올바르지 않습니다"));
    }
    db.execute(
        "UPDATE users SET password=? WHERE id=?",
        params![hash, u.id],
    )?;
    db.execute("DELETE FROM sessions WHERE user_id=?", [u.id])?;
    Ok(Json(json!({"ok":true})))
}
fn ext(p: &FsPath) -> String {
    p.extension()
        .unwrap_or_default()
        .to_string_lossy()
        .to_lowercase()
}
fn image_ext(s: &str) -> bool {
    matches!(s, "jpg" | "jpeg" | "png" | "webp" | "gif" | "bmp")
}
fn file_hash_with_buf(p: &FsPath, buf: &mut [u8]) -> std::io::Result<String> {
    let mut f = std::fs::File::open(p)?;
    let mut hash = Sha256::new();
    loop {
        let n = f.read(buf)?;
        if n == 0 {
            break;
        }
        hash.update(&buf[..n]);
    }
    Ok(hex::encode(hash.finalize()))
}
fn file_stamp(meta: &std::fs::Metadata) -> Option<(i64, String)> {
    let size = i64::try_from(meta.len()).ok()?;
    let modified = meta.modified().ok()?.duration_since(UNIX_EPOCH).ok()?;
    Some((
        size,
        format!("{}:{}", modified.as_secs(), modified.subsec_nanos()),
    ))
}
fn book_title(p: &FsPath, kind: &str) -> String {
    if kind == "folder" {
        p.file_name()
    } else {
        p.file_stem()
    }
    .unwrap_or_default()
    .to_string_lossy()
    .into_owned()
}
#[derive(Serialize)]
struct Page {
    name: String,
    kind: String,
}
fn pages(p: &FsPath, kind: &str) -> ApiResult<Vec<Page>> {
    if kind == "epub" {
        return Ok(epub::parse_epub(p)
            .map_err(err)?
            .into_iter()
            .map(|item| Page {
                name: item.name,
                kind: item.kind,
            })
            .collect());
    }
    let mut out = Vec::new();
    if kind == "archive" {
        let f = std::fs::File::open(p).map_err(err)?;
        let mut z = zip::ZipArchive::new(f).map_err(err)?;
        if z.len() > 50000 {
            return Err(err("압축 파일의 항목이 너무 많습니다"));
        }
        for i in 0..z.len() {
            let f = z.by_index(i).map_err(err)?;
            let name = f.name().to_string();
            if f.is_dir()
                || name.starts_with("__MACOSX/")
                || FsPath::new(&name)
                    .file_name()
                    .is_some_and(|n| n.to_string_lossy().starts_with('.'))
            {
                continue;
            }
            let e = ext(FsPath::new(&name));
            if image_ext(&e) || e == "txt" {
                out.push(Page {
                    name,
                    kind: if e == "txt" { "text" } else { "image" }.into(),
                })
            }
        }
    } else if kind == "folder" {
        for e in std::fs::read_dir(p).map_err(err)? {
            let e = e.map_err(err)?;
            let suffix = ext(&e.path());
            if e.file_type().map_err(err)?.is_file() && (image_ext(&suffix) || suffix == "txt") {
                out.push(Page {
                    name: e.file_name().to_string_lossy().into(),
                    kind: if suffix == "txt" { "text" } else { "image" }.into(),
                })
            }
        }
    } else {
        out.push(Page {
            name: p.file_name().unwrap().to_string_lossy().into(),
            kind: if kind == "txt" { "text" } else { "pdf" }.into(),
        })
    }
    out.sort_by(|a, b| natord::compare(&a.name, &b.name));
    Ok(out)
}
struct ScannedRecord {
    id: String,
    title: String,
    path: String,
    kind: String,
    stamp: Option<(i64, String)>,
    cache_hit: bool,
}
struct ScanMiss {
    fs_path: PathBuf,
    path: String,
    kind: String,
    stamp: Option<(i64, String)>,
}
struct MissOutcome {
    record: Option<ScannedRecord>,
    errors: Vec<String>,
    failed_path: Option<PathBuf>,
}
fn hash_miss(miss: &ScanMiss, buf: &mut [u8]) -> MissOutcome {
    let mut errors = Vec::new();
    let mut cacheable = miss.stamp.is_some();
    let id = if miss.kind == "folder" {
        let items = match pages(&miss.fs_path, &miss.kind) {
            Ok(v) => v,
            Err(e) => {
                errors.push(e.1);
                return MissOutcome {
                    record: None,
                    errors,
                    failed_path: Some(miss.fs_path.clone()),
                };
            }
        };
        let mut h = Sha256::new();
        for item in items {
            match file_hash_with_buf(&miss.fs_path.join(&item.name), buf) {
                Ok(s) => h.update(s.as_bytes()),
                Err(e) => {
                    cacheable = false;
                    errors.push(e.to_string());
                }
            }
        }
        hex::encode(h.finalize())
    } else {
        match file_hash_with_buf(&miss.fs_path, buf) {
            Ok(s) => s,
            Err(e) => {
                errors.push(e.to_string());
                return MissOutcome {
                    record: None,
                    errors,
                    failed_path: Some(miss.fs_path.clone()),
                };
            }
        }
    };
    MissOutcome {
        record: Some(ScannedRecord {
            id,
            title: book_title(&miss.fs_path, &miss.kind),
            path: miss.path.clone(),
            kind: miss.kind.clone(),
            stamp: if cacheable { miss.stamp.clone() } else { None },
            cache_hit: false,
        }),
        errors,
        failed_path: None,
    }
}
fn scan_sync(a: &App) -> ApiResult<Value> {
    let library_roots = roots(a);
    let mut found: Vec<(PathBuf, String, Option<(i64, String)>)> = Vec::new();
    let mut errors = Vec::new();
    let mut failed_paths = Vec::new();
    for root in library_roots.iter() {
        if !root.is_dir() {
            errors.push(format!("저장소 연결 확인: {}", root.display()));
            continue;
        }
        let mut folders = BTreeSet::new();
        let mut folder_items: HashMap<PathBuf, Vec<(String, Option<(i64, String)>)>> =
            HashMap::new();
        let mut root_found: Vec<(PathBuf, String, Option<(i64, String)>)> = Vec::new();
        for e in walkdir::WalkDir::new(root)
            .follow_links(false)
            .into_iter()
            .filter_entry(|e| {
                !e.file_name().to_string_lossy().starts_with('.')
                    && !matches!(e.file_name().to_str(), Some("@eaDir" | "#recycle"))
            })
        {
            let e = match e {
                Ok(e) => e,
                Err(e) => {
                    if let Some(p) = e.path() {
                        failed_paths.push(p.to_path_buf());
                    }
                    errors.push(e.to_string());
                    continue;
                }
            };
            if !e.file_type().is_file() {
                continue;
            }
            let p = e.path();
            let ex = ext(p);
            if image_ext(&ex) {
                let parent = p.parent().unwrap().to_path_buf();
                let stamp = e.metadata().ok().and_then(|m| file_stamp(&m));
                folders.insert(parent.clone());
                folder_items
                    .entry(parent)
                    .or_default()
                    .push((e.file_name().to_string_lossy().into_owned(), stamp));
            } else if ex == "txt" {
                let parent = p.parent().unwrap().to_path_buf();
                let stamp = e.metadata().ok().and_then(|m| file_stamp(&m));
                folder_items
                    .entry(parent)
                    .or_default()
                    .push((e.file_name().to_string_lossy().into_owned(), stamp.clone()));
                root_found.push((p.to_path_buf(), ex, stamp));
            } else if matches!(ex.as_str(), "zip" | "cbz" | "pdf" | "epub") {
                let stamp = e.metadata().ok().and_then(|m| file_stamp(&m));
                root_found.push((
                    p.to_path_buf(),
                    if ex == "zip" || ex == "cbz" {
                        "archive".to_string()
                    } else {
                        ex
                    },
                    stamp,
                ));
            }
        }
        // A loose TXT beside images is part of the folder book, rather than a duplicate standalone book.
        root_found.retain(|(p, k, _)| k != "txt" || !folders.contains(p.parent().unwrap()));
        found.extend(root_found);
        for p in folders {
            let folder_stamp = folder_items.remove(&p).and_then(|mut items| {
                items.sort_by(|a, b| natord::compare(&a.0, &b.0));
                if items.iter().any(|(_, st)| st.is_none()) {
                    return None;
                }
                let mut sh = Sha256::new();
                for (name, st) in &items {
                    let (sz, mt) = st.as_ref().unwrap();
                    sh.update(name.as_bytes());
                    sh.update(b"\0");
                    sh.update(sz.to_le_bytes());
                    sh.update(b"\0");
                    sh.update(mt.as_bytes());
                    sh.update(b"\n");
                }
                Some((items.len() as i64, hex::encode(sh.finalize())))
            });
            found.push((p, "folder".into(), folder_stamp));
        }
    }
    let cached: HashMap<String, (String, i64, String, String)> = {
        let db = a.db.lock().unwrap();
        let mut st = db.prepare(
            "SELECT c.path,c.kind,c.size,c.mtime,c.id FROM scan_cache c JOIN books b ON c.id=b.id",
        )?;
        let rows = st.query_map([], |r| {
            Ok((
                r.get::<_, String>(0)?,
                (
                    r.get::<_, String>(1)?,
                    r.get::<_, i64>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, String>(4)?,
                ),
            ))
        })?;
        rows.collect::<Result<HashMap<_, _>, _>>()?
    };
    let mut records = Vec::with_capacity(found.len());
    let mut misses = Vec::new();
    for (p, kind, stamp) in found {
        let path_str = p.to_string_lossy().into_owned();
        if let (Some((sz, mt)), Some((ckind, csz, cmt, cid))) = (&stamp, cached.get(&path_str)) {
            if ckind == &kind && csz == sz && cmt == mt {
                records.push(ScannedRecord {
                    id: cid.clone(),
                    title: book_title(&p, &kind),
                    path: path_str,
                    kind,
                    stamp,
                    cache_hit: true,
                });
                continue;
            }
        }
        misses.push(ScanMiss {
            fs_path: p,
            path: path_str,
            kind,
            stamp,
        });
    }
    if misses.len() == 1 {
        let mut buf = vec![0u8; 262_144];
        let outcome = hash_miss(&misses[0], &mut buf);
        errors.extend(outcome.errors);
        if let Some(fp) = outcome.failed_path {
            failed_paths.push(fp);
        }
        if let Some(record) = outcome.record {
            records.push(record);
        }
    } else if misses.len() > 1 {
        let workers = std::thread::available_parallelism()
            .map(|n| n.get().clamp(2, 4))
            .unwrap_or(2)
            .min(misses.len());
        let next = AtomicUsize::new(0);
        let outcomes: Vec<Mutex<Option<MissOutcome>>> =
            (0..misses.len()).map(|_| Mutex::new(None)).collect();
        std::thread::scope(|s| {
            for _ in 0..workers {
                s.spawn(|| {
                    let mut buf = vec![0u8; 262_144];
                    loop {
                        let idx = next.fetch_add(1, Ordering::Relaxed);
                        if idx >= misses.len() {
                            break;
                        }
                        let outcome = hash_miss(&misses[idx], &mut buf);
                        *outcomes[idx].lock().unwrap() = Some(outcome);
                    }
                });
            }
        });
        for slot in outcomes {
            if let Some(outcome) = slot.into_inner().unwrap() {
                errors.extend(outcome.errors);
                if let Some(fp) = outcome.failed_path {
                    failed_paths.push(fp);
                }
                if let Some(record) = outcome.record {
                    records.push(record);
                }
            }
        }
    }
    let found_ids: HashSet<&str> = records.iter().map(|r| r.id.as_str()).collect();
    let scanned_paths: HashSet<&str> = records.iter().map(|r| r.path.as_str()).collect();
    let reachable_roots: Vec<&PathBuf> = library_roots.iter().filter(|p| p.is_dir()).collect();
    let mut db = a.db.lock().unwrap();
    let tx = db.transaction()?;
    let mut existing_books: HashMap<String, (String, String, String, bool)> = {
        let mut st = tx.prepare_cached("SELECT id,title,path,kind,available FROM books")?;
        let rows = st.query_map([], |r| {
            Ok((
                r.get::<_, String>(0)?,
                (
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, bool>(4)?,
                ),
            ))
        })?;
        rows.collect::<Result<HashMap<_, _>, _>>()?
    };
    // Remove books deleted under reachable roots. Offline roots are skipped so unmounted shares keep progress.
    if !reachable_roots.is_empty() {
        for (id, (_, path, _, _)) in &existing_books {
            if found_ids.contains(id.as_str()) {
                continue;
            }
            let p = FsPath::new(path);
            if reachable_roots.iter().any(|root| p.starts_with(root)) {
                if failed_paths.iter().any(|fp| p.starts_with(fp)) {
                    tx.prepare_cached("UPDATE books SET available=0 WHERE id=?")?
                        .execute([id])?;
                } else {
                    tx.prepare_cached("DELETE FROM progress WHERE book_id=?")?
                        .execute([id])?;
                    tx.prepare_cached("DELETE FROM books WHERE id=?")?
                        .execute([id])?;
                    tx.prepare_cached("DELETE FROM scan_cache WHERE id=?")?
                        .execute([id])?;
                }
            }
        }
        for cpath in cached.keys() {
            if scanned_paths.contains(cpath.as_str()) {
                continue;
            }
            let p = FsPath::new(cpath);
            if reachable_roots.iter().any(|root| p.starts_with(root)) {
                tx.prepare_cached("DELETE FROM scan_cache WHERE path=?")?
                    .execute([cpath])?;
            }
        }
    }
    for r in &records {
        let unchanged = existing_books.get(&r.id).is_some_and(|(t, p, k, avail)| {
            *avail && t == &r.title && p == &r.path && k == &r.kind
        });
        if !unchanged {
            tx.prepare_cached(
                "INSERT INTO books(id,title,path,kind) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,path=excluded.path,kind=excluded.kind,available=1",
            )?
            .execute(params![r.id, r.title, r.path, r.kind])?;
            existing_books.insert(
                r.id.clone(),
                (r.title.clone(), r.path.clone(), r.kind.clone(), true),
            );
        }
        if !r.cache_hit {
            if let Some((sz, mt)) = &r.stamp {
                tx.prepare_cached(
                    "INSERT OR REPLACE INTO scan_cache(path,kind,size,mtime,id) VALUES(?,?,?,?,?)",
                )?
                .execute(params![r.path, r.kind, sz, mt, r.id])?;
            } else {
                tx.prepare_cached("DELETE FROM scan_cache WHERE path=?")?
                    .execute([&r.path])?;
            }
        }
    }
    tx.execute("DELETE FROM scan_cache WHERE id NOT IN (SELECT id FROM books)", [])?;
    tx.commit()?;
    Ok(json!({"count":records.len(),"errors":errors}))
}
#[derive(Deserialize)]
struct SmbInput {
    host: String,
    #[serde(default = "smb_port")]
    port: u16,
    #[serde(default)]
    username: String,
    #[serde(default)]
    password: String,
    #[serde(default)]
    share: String,
    #[serde(default)]
    subpath: String,
    #[serde(default)]
    name: String,
}
fn smb_port() -> u16 {
    445
}
fn validate_smb(v: &SmbInput) -> ApiResult<()> {
    let host_valid = if v.host.contains(':') {
        v.host.parse::<std::net::Ipv6Addr>().is_ok()
    } else {
        v.host.trim_end_matches('.').split('.').all(|label| {
            !label.is_empty()
                && label.len() <= 63
                && label
                    .as_bytes()
                    .first()
                    .is_some_and(u8::is_ascii_alphanumeric)
                && label
                    .as_bytes()
                    .last()
                    .is_some_and(u8::is_ascii_alphanumeric)
        })
    };
    if !host_valid
        || v.host.is_empty()
        || v.host.len() > 253
        || v.port == 0
        || !v
            .host
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || ".-:".contains(c))
        || v.host.starts_with('-')
        || v.username.len() > 256
        || v.password.len() > 1024
        || [&v.username, &v.password]
            .iter()
            .any(|s| s.chars().any(|c| c.is_control()))
    {
        return Err(err("서버 주소, 포트 또는 로그인 정보를 확인해 주세요"));
    }
    Ok(())
}
async fn smb_probe(
    State(a): State<App>,
    h: HeaderMap,
    Json(v): Json<SmbInput>,
) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    validate_smb(&v)?;
    tokio::time::timeout(
        std::time::Duration::from_secs(3),
        tokio::net::TcpStream::connect((v.host.as_str(), v.port)),
    )
    .await
    .map_err(|_| err("서버 연결 시간이 초과되었습니다"))?
    .map_err(|_| err("SMB 서버에 연결할 수 없습니다"))?;
    Ok(Json(json!({"ok":true,"host":v.host,"port":v.port})))
}
// Auth files never enter SQLite/backups; output is intentionally discarded on errors.
struct SmbTemp(PathBuf);
impl Drop for SmbTemp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}
fn smb_temp(a: &App) -> ApiResult<SmbTemp> {
    use std::os::unix::fs::DirBuilderExt;
    let p = a.data.join(format!(".smb-{}", uuid::Uuid::new_v4()));
    std::fs::DirBuilder::new()
        .mode(0o700)
        .create(&p)
        .map_err(|_| err("임시 폴더 생성 실패"))?;
    Ok(SmbTemp(p))
}
async fn smb_command(
    v: &SmbInput,
    temp: &SmbTemp,
    listing: bool,
    dest: Option<&FsPath>,
) -> ApiResult<String> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    let auth = temp.0.join("auth");
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&auth)
        .map_err(|_| err("인증 파일 생성 실패"))?;
    write!(
        file,
        "username = {}\npassword = {}\n",
        v.username, v.password
    )
    .map_err(|_| err("인증 파일 저장 실패"))?;
    drop(file);
    let mut cmd = tokio::process::Command::new(
        std::env::var("KAME_SMBCLIENT_BIN").unwrap_or_else(|_| "smbclient".into()),
    );
    cmd.kill_on_drop(true)
        .env("LC_ALL", "C.UTF-8")
        .arg("-A")
        .arg(&auth)
        .arg("-p")
        .arg(v.port.to_string());
    if listing {
        cmd.arg("-g").arg("-L").arg(&v.host);
    } else {
        cmd.arg(format!("//{}/{}", v.host, v.share));
        if !v.subpath.is_empty() {
            cmd.arg("-D").arg(&v.subpath);
        }
        cmd.current_dir(dest.unwrap())
            .arg("-c")
            .arg("recurse ON; prompt OFF; mget *");
    }
    if v.username.is_empty() && v.password.is_empty() {
        cmd.arg("-N");
    }
    // Discard stderr: servers/helpers can echo authentication details.
    cmd.stderr(std::process::Stdio::null());
    if !listing {
        cmd.stdout(std::process::Stdio::null());
    }
    let output = tokio::time::timeout(
        std::time::Duration::from_secs(if listing { 20 } else { 1800 }),
        cmd.output(),
    )
    .await
    .map_err(|_| err("SMB 작업 시간이 초과되었습니다"))?
    .map_err(|_| err("smbclient 실행 실패: 서버 설치를 확인해 주세요"))?;
    if !output.status.success() {
        return Err(err(
            "SMB 요청 실패: 계정, 공유폴더 및 접근 권한을 확인해 주세요",
        ));
    }
    Ok(if listing {
        String::from_utf8_lossy(&output.stdout).into_owned()
    } else {
        String::new()
    })
}
async fn smb_shares(
    State(a): State<App>,
    h: HeaderMap,
    Json(v): Json<SmbInput>,
) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    validate_smb(&v)?;
    let temp = smb_temp(&a)?;
    let output = smb_command(&v, &temp, true, None).await?;
    let shares: Vec<_> = output
        .lines()
        .filter_map(|line| {
            let mut fields = line.split('|');
            if fields.next()? == "Disk" {
                fields.next().map(str::to_owned)
            } else {
                None
            }
        })
        .collect();
    Ok(Json(json!({"shares":shares})))
}
async fn smb_connect(
    State(a): State<App>,
    h: HeaderMap,
    Json(v): Json<SmbInput>,
) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    validate_smb(&v)?;
    if v.name.trim().is_empty()
        || v.name.chars().count() > 80
        || v.share.is_empty()
        || v.share
            .chars()
            .any(|c| c.is_control() || "/\\\";".contains(c))
        || v.subpath
            .chars()
            .any(|c| c.is_control() || "\\\";".contains(c))
        || v.subpath.split('/').any(|c| c == ".." || c == ".")
        || v.subpath.starts_with('/')
    {
        return Err(err("저장소 이름, 공유폴더, 상대 하위 경로를 확인해 주세요"));
    }
    let _guard = a.smb_lock.lock().await;
    let id = digest(format!("{}:{}\n{}\n{}", v.host, v.port, v.share, v.subpath).as_bytes());
    let parent = a.data.join("smb");
    std::fs::create_dir_all(&parent).map_err(|_| err("SMB 저장 폴더 생성 실패"))?;
    let path = parent.join(&id);
    let temp = smb_temp(&a)?;
    let stage = temp.0.join("files");
    std::fs::create_dir(&stage).map_err(|_| err("SMB 임시 저장 폴더 생성 실패"))?;
    smb_command(&v, &temp, false, Some(&stage)).await?;
    // Only publish a complete download. Failed downloads leave the prior library intact.
    let previous = temp.0.join("previous");
    if path.exists() {
        std::fs::rename(&path, &previous).map_err(|_| err("기존 저장소 교체 실패"))?;
    }
    if std::fs::rename(&stage, &path).is_err() {
        let _ = std::fs::rename(&previous, &path);
        return Err(err("SMB 저장소 등록 실패"));
    }
    let registration = (|| -> ApiResult<()> {
        let mut all = a.roots.write().unwrap();
        let mut db = a.db.lock().unwrap();
        let tx = db.transaction()?;
        tx.execute("INSERT INTO libraries(path,name) VALUES(?,?) ON CONFLICT(path) DO UPDATE SET name=excluded.name", params![path.to_string_lossy(),v.name.trim()])?;
        tx.execute("INSERT OR REPLACE INTO smb_libraries(id,path,host,port,share,subpath) VALUES(?,?,?,?,?,?)", params![id,path.to_string_lossy(),v.host,v.port,v.share,v.subpath])?;
        tx.commit()?;
        if !all.contains(&path) {
            all.push(path.clone());
        }
        Ok(())
    })();
    if let Err(error) = registration {
        let _ = std::fs::remove_dir_all(&path);
        if previous.exists() {
            let _ = std::fs::rename(&previous, &path);
        }
        return Err(error);
    }
    Ok(Json(json!({"ok":true,"id":id,"scan_required":true})))
}
async fn smb_remove(
    State(a): State<App>,
    h: HeaderMap,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    let _guard = a.smb_lock.lock().await;
    let mut all = a.roots.write().unwrap();
    let mut db = a.db.lock().unwrap();
    let path: String = db
        .query_row("SELECT path FROM smb_libraries WHERE id=?", [&id], |r| {
            r.get(0)
        })
        .optional()?
        .ok_or(err("SMB 저장소가 없습니다"))?;
    let tx = db.transaction()?;
    tx.execute("DELETE FROM smb_libraries WHERE id=?", [&id])?;
    tx.execute("DELETE FROM libraries WHERE path=?", [&path])?;
    tx.execute(
        "UPDATE books SET available=0 WHERE substr(path,1,length(?)+1)=? || '/'",
        params![path, path],
    )?;
    tx.commit()?;
    all.retain(|p| p != FsPath::new(&path));
    // Keep cached files and reading progress; removing a connection never deletes books.
    Ok(Json(json!({"ok":true})))
}

async fn scan(State(a): State<App>, h: HeaderMap) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    let _guard = a.smb_lock.clone().lock_owned().await;
    Ok(Json(
        tokio::task::spawn_blocking(move || {
            let _guard = _guard;
            scan_sync(&a)
        })
        .await
        .map_err(err)??,
    ))
}
fn roots(a: &App) -> Vec<PathBuf> {
    a.roots.read().unwrap().clone()
}
fn allowed_library(a: &App, path: &FsPath) -> bool {
    a.mounts
        .iter()
        .filter_map(|p| p.canonicalize().ok())
        .any(|p| path.starts_with(p))
        && !a
            .data
            .canonicalize()
            .map(|p| path.starts_with(p))
            .unwrap_or(false)
}
async fn libraries(State(a): State<App>, h: HeaderMap) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    let paths = roots(&a);
    let db = a.db.lock().unwrap();
    let rows = paths.iter().map(|p| {
        let name: Option<String> = db.query_row("SELECT name FROM libraries WHERE path=?", [p.to_string_lossy().as_ref()], |r| r.get(0)).optional().unwrap_or(None);
        let smb: Option<(String,String,u16,String,String)> = db.query_row("SELECT id,host,port,share,subpath FROM smb_libraries WHERE path=?", [p.to_string_lossy().as_ref()], |r| Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?,r.get(4)?))).optional()?;
        Ok(json!({"smb":smb.map(|(id,host,port,share,subpath)| json!({"id":id,"host":host,"port":port,"share":share,"subpath":subpath})),"path":p,"connected":std::fs::read_dir(p).is_ok(),"name":name.clone().unwrap_or_else(|| p.file_name().unwrap_or_default().to_string_lossy().into_owned()),"source":if name.is_some(){"settings"}else{"docker"}}))
    }).collect::<ApiResult<Vec<_>>>()?;
    Ok(Json(json!(rows)))
}
#[derive(Deserialize)]
struct LibraryInput {
    name: String,
    path: String,
}
async fn add_library(
    State(a): State<App>,
    h: HeaderMap,
    Json(v): Json<LibraryInput>,
) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    let name = v.name.trim();
    if name.is_empty() || name.chars().count() > 80 {
        return Err(err("저장소 이름을 1~80자로 입력해 주세요"));
    }
    let input = FsPath::new(v.path.trim());
    if !input.is_absolute() {
        return Err(err("컨테이너 내부의 절대 경로를 입력해 주세요"));
    }
    let path = input.canonicalize().map_err(|_| {
        err("폴더를 찾을 수 없습니다. Docker 볼륨 연결과 내부 경로를 확인해 주세요")
    })?;
    if !allowed_library(&a, &path) {
        return Err(err(
            "Docker의 /library 아래에 연결한 폴더 또는 허용된 저장소 경로를 입력해 주세요",
        ));
    }
    std::fs::read_dir(&path)
        .map_err(|_| err("폴더를 읽을 수 없습니다. 접근 권한을 확인해 주세요"))?;
    let mut all = a.roots.write().unwrap();
    if all.iter().any(|p| {
        p.canonicalize()
            .map(|p| path.starts_with(&p) || p.starts_with(&path))
            .unwrap_or(false)
    }) {
        return Err(err(
            "이미 등록되어 있거나 기존 저장소에 포함되는 경로입니다",
        ));
    }
    a.db.lock().unwrap().execute(
        "INSERT INTO libraries(path,name) VALUES(?,?)",
        params![path.to_string_lossy(), name],
    )?;
    all.push(path);
    Ok(Json(json!({"ok":true})))
}
async fn books(State(a): State<App>, h: HeaderMap) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    let library_roots = roots(&a);
    let db = a.db.lock().unwrap();
    let mut s=db.prepare("SELECT b.id,b.title,b.kind,b.available,b.cover,COALESCE(p.fraction,0),COALESCE(p.finished,0),COALESCE(p.updated,0),b.path FROM books b LEFT JOIN progress p ON b.id=p.book_id AND p.user_id=? ORDER BY b.title")?;
    let rows=s.query_map([u.id],|r| { let path:String=r.get(8)?; let folder=library_roots.iter().find_map(|root| FsPath::new(&path).strip_prefix(root).ok()).and_then(|rel|rel.parent()).map(|p|p.components().map(|c|c.as_os_str().to_string_lossy().into_owned()).collect::<Vec<_>>()).unwrap_or_default(); Ok(json!({"id":r.get::<_,String>(0)?,"title":r.get::<_,String>(1)?,"kind":r.get::<_,String>(2)?,"available":r.get::<_,bool>(3)?,"cover":r.get::<_,i64>(4)?,"fraction":r.get::<_,f64>(5)?,"finished":r.get::<_,bool>(6)?,"updated":r.get::<_,i64>(7)?,"folder":folder})) })?.collect::<Result<Vec<_>,_>>()?;
    Ok(Json(json!(rows)))
}
fn book(a: &App, id: &str) -> ApiResult<(PathBuf, String, String)> {
    let db = a.db.lock().unwrap();
    let row = db
        .query_row("SELECT path,kind,title FROM books WHERE id=?", [id], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
            ))
        })
        .optional()?
        .ok_or(err("작품이 없습니다"))?;
    drop(db);
    let path = FsPath::new(&row.0)
        .canonicalize()
        .map_err(|_| err("저장소에 연결할 수 없습니다"))?;
    if !roots(&a)
        .iter()
        .filter_map(|r| r.canonicalize().ok())
        .any(|r| path.starts_with(r))
    {
        return Err(err("허용되지 않은 저장소입니다"));
    }
    Ok((path, row.1, row.2))
}
async fn manifest(
    State(a): State<App>,
    h: HeaderMap,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    let (p, k, t) = book(&a, &id)?;
    let list = pages(&p, &k)?;
    let db = a.db.lock().unwrap();
    let progress: Option<String> = db
        .query_row(
            "SELECT position FROM progress WHERE user_id=? AND book_id=?",
            params![u.id, id],
            |r| r.get(0),
        )
        .optional()?;
    Ok(Json(
        json!({"title":t,"kind":k,"pages":list,"position":progress.and_then(|s|serde_json::from_str::<Value>(&s).ok()).unwrap_or(json!({"item":0,"offset":0}))}),
    ))
}
fn page_bytes(p: &FsPath, k: &str, index: usize) -> ApiResult<(Vec<u8>, String)> {
    if k == "epub" {
        let list = epub::parse_epub(p).map_err(err)?;
        let item = list.get(index).ok_or(err("페이지가 없습니다"))?;
        return match &item.source {
            epub::EpubPageSource::Text(content) => Ok((
                content.as_bytes().to_vec(),
                "text/plain; charset=utf-8".into(),
            )),
            epub::EpubPageSource::Image(zip_name) => {
                let mut z =
                    zip::ZipArchive::new(std::fs::File::open(p).map_err(err)?).map_err(err)?;
                let bytes = epub::read_zip_bytes(&mut z, zip_name).map_err(err)?;
                Ok((
                    bytes,
                    mime_guess::from_path(zip_name)
                        .first_or_octet_stream()
                        .to_string(),
                ))
            }
        };
    }
    let list = pages(p, k)?;
    let item = list.get(index).ok_or(err("페이지가 없습니다"))?;
    let name = &item.name;
    let data = if k == "archive" {
        let mut z = zip::ZipArchive::new(std::fs::File::open(p).map_err(err)?).map_err(err)?;
        let f = z.by_name(name).map_err(err)?;
        if f.size() > 100 * 1024 * 1024 {
            return Err(err("페이지 크기가 100MB를 초과합니다"));
        }
        let mut v = Vec::new();
        f.take(100 * 1024 * 1024 + 1)
            .read_to_end(&mut v)
            .map_err(err)?;
        if v.len() > 100 * 1024 * 1024 {
            return Err(err("페이지 크기 제한 초과"));
        }
        v
    } else {
        let target = if k == "folder" {
            p.join(name)
        } else {
            p.to_path_buf()
        };
        let real = target.canonicalize().map_err(err)?;
        if k == "folder" && !real.starts_with(p) {
            return Err(err("잘못된 경로입니다"));
        }
        if std::fs::metadata(&real).map_err(err)?.len() > 100 * 1024 * 1024 {
            return Err(err("파일 크기가 100MB를 초과합니다"));
        }
        std::fs::read(real).map_err(err)?
    };
    if item.kind == "text" {
        let s = if data.starts_with(&[0xff, 0xfe]) {
            encoding_rs::UTF_16LE.decode(&data).0.into_owned()
        } else if data.starts_with(&[0xfe, 0xff]) {
            encoding_rs::UTF_16BE.decode(&data).0.into_owned()
        } else {
            String::from_utf8(data.clone())
                .unwrap_or_else(|_| encoding_rs::EUC_KR.decode(&data).0.into_owned())
        };
        Ok((
            s.trim_start_matches('\u{feff}').as_bytes().to_vec(),
            "text/plain; charset=utf-8".into(),
        ))
    } else {
        Ok((
            data,
            mime_guess::from_path(name)
                .first_or_octet_stream()
                .to_string(),
        ))
    }
}
async fn page(
    State(a): State<App>,
    h: HeaderMap,
    Path((id, index)): Path<(String, usize)>,
) -> ApiResult<Response> {
    user(&a, &h)?;
    let (p, k, _) = book(&a, &id)?;
    let (bytes, mime) = tokio::task::spawn_blocking(move || page_bytes(&p, &k, index))
        .await
        .map_err(err)??;
    Ok((
        [
            (header::CONTENT_TYPE, mime),
            (header::CACHE_CONTROL, "private, max-age=3600".into()),
            (header::X_CONTENT_TYPE_OPTIONS, "nosniff".into()),
        ],
        bytes,
    )
        .into_response())
}
async fn save_progress(
    State(a): State<App>,
    h: HeaderMap,
    Path(id): Path<String>,
    Json(v): Json<Value>,
) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    let fraction = v["fraction"].as_f64().unwrap_or(0.).clamp(0., 1.);
    let position = serde_json::to_string(&v["position"]).map_err(err)?;
    if position.len() > 8192 {
        return Err(err("진행도 데이터가 너무 큽니다"));
    }
    a.db.lock().unwrap().execute("INSERT INTO progress(user_id,book_id,position,fraction,finished,updated) VALUES(?,?,?,?,?,?) ON CONFLICT(user_id,book_id) DO UPDATE SET position=excluded.position,fraction=excluded.fraction,finished=excluded.finished,updated=excluded.updated",params![u.id,id,position,fraction,v["finished"].as_bool().unwrap_or(false),now()])?;
    Ok(Json(json!({"ok":true})))
}
async fn delete_progress(
    State(a): State<App>,
    h: HeaderMap,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    a.db.lock().unwrap().execute(
        "DELETE FROM progress WHERE user_id=? AND book_id=?",
        params![u.id, id],
    )?;
    Ok(Json(json!({"ok":true})))
}
async fn reset_progress(
    State(a): State<App>,
    h: HeaderMap,
    Json(v): Json<Value>,
) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    let ids = v["ids"]
        .as_array()
        .ok_or_else(|| err("책 ID 목록이 필요합니다"))?;
    if ids.len() > 5000
        || ids
            .iter()
            .any(|id| id.as_str().is_none_or(|s| s.is_empty() || s.len() > 128))
    {
        return Err(err("잘못된 책 ID 목록"));
    }
    let mut db = a.db.lock().unwrap();
    let tx = db.transaction()?;
    for id in ids {
        tx.execute(
            "DELETE FROM progress WHERE user_id=? AND book_id=?",
            params![u.id, id.as_str().unwrap()],
        )?;
    }
    tx.commit()?;
    Ok(Json(json!({"ok":true})))
}
async fn cover(
    State(a): State<App>,
    h: HeaderMap,
    Path(id): Path<String>,
    Json(v): Json<Value>,
) -> ApiResult<Json<Value>> {
    admin(&a, &h)?;
    let n = v["page"]
        .as_u64()
        .ok_or(err("표지 페이지 번호가 필요합니다"))?;
    let (p, k, _) = book(&a, &id)?;
    let ps = pages(&p, &k)?;
    if ps.get(n as usize).is_none_or(|p| p.kind != "image") {
        return Err(err("이미지 페이지만 표지로 선택할 수 있습니다"));
    }
    a.db.lock()
        .unwrap()
        .execute("UPDATE books SET cover=? WHERE id=?", params![n, id])?;
    Ok(Json(json!({"ok":true})))
}
async fn get_settings(State(a): State<App>, h: HeaderMap) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    let s: Option<String> =
        a.db.lock()
            .unwrap()
            .query_row("SELECT value FROM settings WHERE user_id=?", [u.id], |r| {
                r.get(0)
            })
            .optional()?;
    Ok(Json(
        s.and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or(json!({})),
    ))
}
async fn settings(
    State(a): State<App>,
    h: HeaderMap,
    Json(v): Json<Value>,
) -> ApiResult<Json<Value>> {
    let u = user(&a, &h)?;
    let s = v.to_string();
    if !v.is_object() {
        return Err(err("설정은 JSON 객체여야 합니다"));
    }
    if s.len() > 131072 {
        return Err(err("설정 크기 초과"));
    }
    a.db.lock().unwrap().execute(
        "INSERT INTO settings VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET value=excluded.value",
        params![u.id, s],
    )?;
    Ok(Json(json!({"ok":true})))
}
fn backup_file(a: &App) -> ApiResult<PathBuf> {
    let p = a.data.join("backups").join(format!(
        "kame-{}-{}.sqlite",
        now(),
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(p.parent().unwrap()).map_err(err)?;
    a.db.lock()
        .unwrap()
        .backup(rusqlite::DatabaseName::Main, &p, None)?;
    Ok(p)
}
async fn backup(State(a): State<App>, h: HeaderMap) -> ApiResult<Response> {
    admin(&a, &h)?;
    let path = backup_file(&a)?;
    let b = tokio::fs::read(path).await.map_err(err)?;
    Ok((
        [
            (header::CONTENT_TYPE, "application/octet-stream"),
            (
                header::CONTENT_DISPOSITION,
                "attachment; filename=kame-backup.sqlite",
            ),
        ],
        b,
    )
        .into_response())
}
async fn request_guard(req: axum::extract::Request, next: axum::middleware::Next) -> Response {
    if !matches!(
        *req.method(),
        axum::http::Method::GET | axum::http::Method::HEAD | axum::http::Method::OPTIONS
    ) {
        if let Some(origin) = req
            .headers()
            .get(header::ORIGIN)
            .and_then(|v| v.to_str().ok())
        {
            let authority = origin
                .parse::<axum::http::Uri>()
                .ok()
                .and_then(|u| u.authority().map(|a| a.to_string()));
            let host = req
                .headers()
                .get(header::HOST)
                .and_then(|v| v.to_str().ok());
            if authority.as_deref() != host {
                return ApiError(
                    StatusCode::FORBIDDEN,
                    "다른 사이트의 요청을 허용하지 않습니다".into(),
                )
                .into_response();
            }
        }
    }
    let mut response = next.run(req).await;
    response
        .headers_mut()
        .insert(header::X_CONTENT_TYPE_OPTIONS, "nosniff".parse().unwrap());
    response
        .headers_mut()
        .insert(header::X_FRAME_OPTIONS, "DENY".parse().unwrap());
    response
        .headers_mut()
        .insert(header::REFERRER_POLICY, "same-origin".parse().unwrap());
    response
}
#[tokio::main]
async fn main() {
    let data = PathBuf::from(std::env::var("KAME_DATA_DIR").unwrap_or("data".into()));
    std::fs::create_dir_all(&data).unwrap();
    let data = data.canonicalize().unwrap();
    let db = Connection::open(data.join("kame.sqlite")).unwrap();
    let existing: i64 = db
        .query_row("PRAGMA user_version", [], |r| r.get(0))
        .unwrap();
    if existing > 1 {
        panic!("이 데이터베이스는 더 최신 Kame 버전으로 생성되었습니다")
    }
    let a = App {
        db: Arc::new(Mutex::new(db)),
        roots: Arc::new(RwLock::new(
            std::env::var("KAME_LIBRARY_ROOTS")
                .unwrap_or("/library/main".into())
                .split(';')
                .filter(|p| !p.trim().is_empty())
                .map(PathBuf::from)
                .collect(),
        )),
        mounts: Arc::new(
            std::env::var("KAME_LIBRARY_MOUNTS")
                .unwrap_or_else(|_| {
                    format!(
                        "/library;{}",
                        std::env::var("KAME_LIBRARY_ROOTS").unwrap_or_default()
                    )
                })
                .split(';')
                .filter(|p| !p.trim().is_empty())
                .map(PathBuf::from)
                .collect(),
        ),
        data,
        smb_lock: Arc::new(tokio::sync::Mutex::new(())),
        secure: std::env::var("KAME_SECURE_COOKIE").unwrap_or_default() == "true",
    };
    if existing > 0 {
        backup_file(&a).expect("시작 전 백업 실패");
    }
    initialize(&a.db.lock().unwrap()).unwrap();
    {
        let db = a.db.lock().unwrap();
        let mut st = db
            .prepare("SELECT path FROM libraries ORDER BY rowid")
            .unwrap();
        let saved = st
            .query_map([], |r| r.get::<_, String>(0))
            .unwrap()
            .collect::<Result<Vec<_>, _>>()
            .unwrap();
        for p in saved {
            let p = PathBuf::from(p);
            if !a.roots.read().unwrap().contains(&p) {
                a.roots.write().unwrap().push(p);
            }
        }
    }
    let api = Router::new()
        .route("/status", get(status))
        .route("/setup", post(setup))
        .route("/login", post(login))
        .route("/me", get(me))
        .route("/logout", post(logout))
        .route("/sessions", delete(revoke))
        .route("/password", put(password))
        .route("/users", get(users).post(create_user))
        .route("/users/{id}", put(update_user))
        .route("/libraries", get(libraries).post(add_library))
        .route("/smb/probe", post(smb_probe))
        .route("/smb/shares", post(smb_shares))
        .route("/smb/connect", post(smb_connect))
        .route("/smb/{id}", delete(smb_remove))
        .route("/scan", post(scan))
        .route("/books", get(books))
        .route("/books/{id}", get(manifest))
        .route("/books/{id}/pages/{index}", get(page))
        .route(
            "/books/{id}/progress",
            put(save_progress).delete(delete_progress),
        )
        .route("/progress/reset", post(reset_progress))
        .route("/books/{id}/cover", put(cover))
        .route("/settings", get(get_settings).put(settings))
        .route("/backup", get(backup))
        .with_state(a);
    let app = Router::new()
        .nest("/api", api)
        .fallback_service(ServeDir::new(
            std::env::var("KAME_WEB_DIR").unwrap_or("web".into()),
        ))
        .layer(axum::extract::DefaultBodyLimit::max(32768))
        .layer(axum::middleware::from_fn(request_guard));
    let addr = std::env::var("KAME_LISTEN").unwrap_or("0.0.0.0:8080".into());
    let listener = tokio::net::TcpListener::bind(&addr).await.unwrap();
    println!("Kame: http://{addr}");
    axum::serve(listener, app).await.unwrap();
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn migration_keeps_data() {
        let c = Connection::open_in_memory().unwrap();
        initialize(&c).unwrap();
        c.execute(
            "INSERT INTO users(username,password,admin) VALUES('owner','hash',1)",
            [],
        )
        .unwrap();
        initialize(&c).unwrap();
        assert_eq!(
            c.query_row("SELECT count(*) FROM users", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            1
        );
    }
    #[test]
    fn sorting_and_encoding() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join("10.txt"), b"ten").unwrap();
        std::fs::write(dir.path().join("2.txt"), b"two").unwrap();
        let ps = pages(dir.path(), "folder").unwrap();
        assert_eq!(ps[0].name, "2.txt");
    }
    #[test]
    fn password_rules() {
        assert!(hash_password("short").is_err());
        let h = hash_password("correct-password").unwrap();
        assert!(Argon2::default()
            .verify_password(b"correct-password", &PasswordHash::new(&h).unwrap())
            .is_ok());
    }
    #[test]
    fn scan_cache_hits_invalidates_and_cleans_up() {
        let dir = tempfile::tempdir().unwrap();
        let lib = dir.path().join("lib");
        let comic = lib.join("Comic");
        std::fs::create_dir_all(&comic).unwrap();
        std::fs::write(comic.join("1.png"), b"img1").unwrap();
        std::fs::write(comic.join("note.txt"), b"note1").unwrap();
        std::fs::write(lib.join("story.txt"), b"hello").unwrap();

        let db = Connection::open_in_memory().unwrap();
        initialize(&db).unwrap();
        let app = App {
            db: Arc::new(Mutex::new(db)),
            roots: Arc::new(RwLock::new(vec![lib.clone()])),
            mounts: Arc::new(vec![lib.clone()]),
            data: dir.path().to_path_buf(),
            secure: false,
            smb_lock: Arc::new(tokio::sync::Mutex::new(())),
        };

        let r1 = scan_sync(&app).unwrap();
        assert_eq!(r1["count"], 2);
        let story_id_1: String = app
            .db
            .lock()
            .unwrap()
            .query_row("SELECT id FROM books WHERE title='story'", [], |r| r.get(0))
            .unwrap();
        let comic_id_1: String = app
            .db
            .lock()
            .unwrap()
            .query_row("SELECT id FROM books WHERE title='Comic'", [], |r| r.get(0))
            .unwrap();
        assert_eq!(
            app.db
                .lock()
                .unwrap()
                .query_row("SELECT count(*) FROM scan_cache", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            2
        );

        // Second scan on untouched files keeps same IDs and cache rows.
        let r2 = scan_sync(&app).unwrap();
        assert_eq!(r2["count"], 2);
        let story_id_2: String = app
            .db
            .lock()
            .unwrap()
            .query_row("SELECT id FROM books WHERE title='story'", [], |r| r.get(0))
            .unwrap();
        assert_eq!(story_id_1, story_id_2);

        // Modifying either standalone file or a file inside folder book updates its ID and purges old row.
        std::fs::write(lib.join("story.txt"), b"hello-updated").unwrap();
        std::fs::write(comic.join("2.png"), b"img2").unwrap();
        let r3 = scan_sync(&app).unwrap();
        assert_eq!(r3["count"], 2);
        let story_id_3: String = app
            .db
            .lock()
            .unwrap()
            .query_row("SELECT id FROM books WHERE title='story'", [], |r| r.get(0))
            .unwrap();
        let comic_id_3: String = app
            .db
            .lock()
            .unwrap()
            .query_row("SELECT id FROM books WHERE title='Comic'", [], |r| r.get(0))
            .unwrap();
        assert_ne!(story_id_1, story_id_3);
        assert_ne!(comic_id_1, comic_id_3);
        assert_eq!(
            app.db
                .lock()
                .unwrap()
                .query_row("SELECT count(*) FROM books", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            2
        );

        // Deleting a file removes both books and scan_cache entries.
        std::fs::remove_file(lib.join("story.txt")).unwrap();
        let r4 = scan_sync(&app).unwrap();
        assert_eq!(r4["count"], 1);
        assert_eq!(
            app.db
                .lock()
                .unwrap()
                .query_row("SELECT count(*) FROM scan_cache", [], |r| r.get::<_, i64>(0))
                .unwrap(),
            1
        );
    }
}
