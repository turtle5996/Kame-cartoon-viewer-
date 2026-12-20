const $ = (s) => document.querySelector(s),
  app = $("#app");
const escape = (s) =>
  String(s ?? "").replace(
    /[&<>"']/g,
    (c) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[
        c
      ],
  );
let me,
  books = [],
  view = "all",
  folderPath = [],
  settings = {
    theme: "light",
    spread: "auto",
    direction: "ltr",
    transition: "curl",
    coverSingle: false,
    alwaysShowChrome: false,
    font: 19,
    line: 1.9,
    fit: "screen",
    folderSettings: {},
  },
  reader = null,
  saveTimer,
  resizeTimer;
function toast(s) {
  const el = $("#toast");
  el.className = "toast";
  el.textContent = s;
  clearTimeout(el.timer);
  el.timer = setTimeout(() => {
    el.textContent = "";
    el.className = "";
  }, 4200);
}
async function api(path, method = "GET", body) {
  const r = await fetch("/api" + path, {
    method,
    headers: body ? { "Content-Type": "application/json" } : {},
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await r.json();
  if (!r.ok) {
    if (r.status === 401 && me) {
      me = null;
      reader = null;
      auth(false);
    }
    throw Error(data.error || "요청에 실패했습니다");
  }
  return data;
}
function bookSettingKey(book) {
  if (!book) return null;
  const folder = Array.isArray(book.folder) ? book.folder : [];
  return folder.length ? "f:" + JSON.stringify(folder) : "b:" + book.id;
}
function cleanFolderSettings(value) {
  const result = {};
  if (!value || typeof value !== "object" || Array.isArray(value)) return result;
  for (const [scope, raw] of Object.entries(value)) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) continue;
    const row = {};
    for (const [key, v] of Object.entries(raw)) {
      if (key === "spread" && ["auto", "single", "double"].includes(v)) row[key] = v;
      if (key === "direction" && ["ltr", "rtl"].includes(v)) row[key] = v;
      if (key === "transition" && ["none", "slide", "curl", "scroll"].includes(v)) row[key] = v;
      if (key === "coverSingle" && typeof v === "boolean") row[key] = v;
      if (key === "alwaysShowChrome" && typeof v === "boolean") row[key] = v;
      if (key === "font" && typeof v === "number" && Number.isFinite(v)) row[key] = Math.max(14, Math.min(32, v));
      if (key === "line" && [1.5, 1.9, 2.3].includes(v)) row[key] = v;
    }
    if (Object.keys(row).length) result[scope] = row;
  }
  return result;
}
function activeSettings() {
  const override = typeof reader !== "undefined" && reader && settings.folderSettings?.[bookSettingKey(reader)];
  return { ...settings, ...(override || {}), theme: settings.theme };
}
function setBookSetting(key, value) {
  const scope = bookSettingKey(reader);
  if (!scope) return;
  settings.folderSettings ||= {};
  (settings.folderSettings[scope] ||= {})[key] = value;
}
function clearBookOverride() {
  const scope = bookSettingKey(reader);
  if (scope) delete settings.folderSettings?.[scope];
}
function theme() {
  document.body.dataset.theme = settings.theme;
  document.querySelector("meta[name=theme-color]").content =
    settings.theme === "dark" ? "#0c1927" : "#f2f6fa";
}
async function saveSettings() {
  theme();
  try {
    await api("/settings", "PUT", settings);
  } catch (e) {
    toast(e.message);
  }
}
function segMarkup(id, options, value) {
  return `<div class="seg-pills" id="${id}" role="group" data-value="${escape(value)}">${options
    .map(
      ([v, label]) =>
        `<button type="button" data-val="${escape(v)}" class="${String(value) === String(v) ? "active" : ""}">${label}</button>`,
    )
    .join("")}</div>`;
}
function bindSegControl(el, value, onChange) {
  if (!el) return;
  const sync = (next) => {
    el.dataset.value = String(next);
    el.querySelectorAll("[data-val]").forEach((b) =>
      b.classList.toggle("active", b.dataset.val === String(next)),
    );
  };
  sync(value);
  el._syncSeg = sync;
  el.querySelectorAll("[data-val]").forEach((b) => {
    b.onclick = () => {
      sync(b.dataset.val);
      onChange(b.dataset.val);
    };
  });
}
async function boot() {
  try {
    const s = await api("/status");
    if (s.setup_required) return auth(true);
    try {
      me = await api("/me");
    } catch {
      return auth(false);
    }
    settings = { ...settings, ...(await api("/settings")) };
    delete settings.waveVolume;
    settings.fit = "screen";
    settings.coverSingle = settings.coverSingle === true;
    settings.alwaysShowChrome = settings.alwaysShowChrome === true;
    settings.folderSettings = cleanFolderSettings(settings.folderSettings);
    if (!["none", "slide", "curl", "scroll"].includes(settings.transition)) settings.transition = "none";
    theme();
    books = await api("/books");
    home();
  } catch (e) {
    app.innerHTML = `<div class="auth"><div class="card"><div class="brand"><span class="brand-mark"><img src="logo.png" alt=""></span>Kame</div><div class="auth-hero"><span class="eyebrow">CONNECTION ERROR</span><h2>서버에 연결할 수 없습니다</h2><p>${escape(e.message)}</p></div><button class="primary" onclick="location.reload()">다시 연결</button></div></div>`;
  }
}
function auth(setup) {
  app.innerHTML = `<main class="auth"><form class="card" id="auth"><div class="brand"><span class="brand-mark"><img src="logo.png" alt=""></span>Kame</div><div class="auth-hero"><p class="eyebrow">YOUR QUIET READING SPACE</p><h2>${setup ? "나만의 서재를 시작하세요" : "다시 만나서 반가워요"}</h2><p>${setup ? "최초 관리자 계정을 만들어 주세요. 이후 지인 계정은 설정에서 추가할 수 있습니다." : "읽던 이야기, 멈췄던 페이지에서 이어가세요."}</p></div><div class="auth-fields"><label>아이디<input name="username" autocomplete="username" placeholder="아이디 입력" required maxlength="80"></label><label>비밀번호<input name="password" type="password" placeholder="${setup ? "10자 이상 입력" : "비밀번호 입력"}" autocomplete="${setup ? "new-password" : "current-password"}" minlength="${setup ? 10 : 1}" required></label></div>${setup ? "<small>비밀번호는 10자 이상으로 설정해 주세요.</small>" : '<label class="check"><input name="remember" type="checkbox" checked>로그인 유지 · 30일</label>'}<p class="error" id="authError" role="alert"></p><button class="primary">${setup ? "관리자 계정 만들기" : "로그인"}</button></form></main>`;
  $("#auth").onsubmit = async (e) => {
    e.preventDefault();
    const f = new FormData(e.target),
      button = e.target.querySelector("button");
    button.disabled = true;
    try {
      const c = {
        username: f.get("username").trim(),
        password: f.get("password"),
        remember: f.get("remember") === "on",
      };
      if (setup) await api("/setup", "POST", c);
      await api("/login", "POST", c);
      await boot();
    } catch (err) {
      $("#authError").textContent = err.message;
    } finally {
      button.disabled = false;
    }
  };
}
function home() {
  cancelPageTransition();
  closeReaderSettings();
  reader = null;
  const initial = escape((me.username || "?").slice(0, 1).toUpperCase());
  app.innerHTML = `<div class="shell"><aside class="sidebar"><div class="brand"><span class="brand-mark"><img src="logo.png" alt=""></span>Kame</div><nav aria-label="서재 메뉴"><button data-view="all">▦ 전체 서재</button><button data-view="reading">◷ 읽는 중</button><button data-view="finished">✓ 완독</button><button data-view="settings">⚙ 설정</button></nav><footer><span>잔잔한 파도처럼,<br>이야기 속으로.</span><div class="user-pill"><span class="avatar-circle">${initial}</span><strong>${escape(me.username)}</strong></div><button id="logout">로그아웃</button></footer></aside><main class="main"><div class="topbar"><div class="topbar-brand"><div class="brand"><span class="brand-mark"><img src="logo.png" alt=""></span>Kame</div><button id="mobileLogoutTop" class="pill-btn mobile-logout">로그아웃</button></div><div class="search-wrap"><input class="search" id="search" placeholder="서재에서 작품 찾기" aria-label="작품 검색"></div><div class="topbar-actions"><button id="theme" class="pill-btn">${settings.theme === "dark" ? "☼ 라이트" : "☾ 다크"}</button></div></div><div id="content"></div><footer class="app-legal-footer"><span>Kame · MIT License</span><button type="button" id="openLicensesFooter" class="link-btn">오픈소스 라이선스</button></footer></main></div>`;
  document.querySelectorAll("[data-view]").forEach(
    (b) =>
      (b.onclick = () => {
        view = b.dataset.view;
        folderPath = [];
        renderHome();
      }),
  );
  const doLogout = async () => {
    await api("/logout", "POST");
    me = null;
    auth(false);
  };
  $("#logout").onclick = doLogout;
  $("#mobileLogoutTop").onclick = doLogout;
  $("#openLicensesFooter").onclick = openLicensesDialog;
  $("#theme").onclick = () => {
    settings.theme = settings.theme === "dark" ? "light" : "dark";
    saveSettings();
    home();
  };
  $("#search").oninput = renderHome;
  renderHome();
}
function finishedEntries(allBooks, rawQuery = "") {
  const q = (rawQuery || "").normalize("NFC").toLowerCase();
  const cmp = (a, b) => a.normalize("NFC").localeCompare(b.normalize("NFC"), "ko", { numeric: true });
  const byFolder = new Map();
  const rootBooks = [];
  for (const b of allBooks) {
    const path = Array.isArray(b.folder) ? b.folder : [];
    if (path.length === 0) {
      if (b.finished && (!q || b.title.normalize("NFC").toLowerCase().includes(q))) rootBooks.push(b);
      continue;
    }
    const key = JSON.stringify(path);
    if (!byFolder.has(key)) byFolder.set(key, []);
    byFolder.get(key).push(b);
  }
  const folders = [];
  for (const items of byFolder.values()) {
    if (!items.length || !items.every((b) => b.finished)) continue;
    const sorted = [...items].sort((a, b) => cmp(a.title, b.title));
    const folder = sorted[0].folder;
    if (q && ![...folder, ...sorted.map((b) => b.title)].join("/").normalize("NFC").toLowerCase().includes(q)) continue;
    const coverBook = sorted.find((b) => b.available && ["archive", "folder", "epub"].includes(b.kind))
      || sorted.find((b) => ["archive", "folder", "epub"].includes(b.kind))
      || sorted[0];
    folders.push({
      folder,
      name: folder.at(-1),
      parent: folder.slice(0, -1).join(" / "),
      items: sorted,
      coverBook,
    });
  }
  folders.sort((a, b) => cmp(a.name, b.name) || cmp(a.parent, b.parent));
  rootBooks.sort((a, b) => cmp(a.title, b.title));
  return { folders, rootBooks };
}
function renderHome() {
  document
    .querySelectorAll("[data-view]")
    .forEach((b) => b.classList.toggle("active", b.dataset.view === view));
  if (view === "settings") return renderSettings();
  const query = $("#search").value.normalize("NFC").toLowerCase();
  let rows = [];
  const folders = new Map();
  let finishedFolders = [];
  if (view === "finished") {
    const finished = finishedEntries(books, query);
    finishedFolders = finished.folders;
    rows = finished.rootBooks;
  } else {
    rows = books
      .filter((b) =>
        [...(b.folder || []), b.title]
          .join("/")
          .normalize("NFC")
          .toLowerCase()
          .includes(query),
      )
      .filter((b) => (view === "reading" ? b.fraction > 0 && !b.finished : true));
    rows.sort((a, b) =>
      a.title
        .normalize("NFC")
        .localeCompare(b.title.normalize("NFC"), "ko", { numeric: true }),
    );
    if (view === "all" && !query) {
      rows = rows.filter((b) =>
        folderPath.every((p, i) => (b.folder || [])[i] === p),
      );
      for (const b of rows) {
        const path = b.folder || [];
        if (path.length > folderPath.length) {
          const name = path[folderPath.length];
          if (!folders.has(name)) folders.set(name, []);
          folders.get(name).push(b);
        }
      }
      rows = rows.filter((b) => (b.folder || []).length === folderPath.length);
    }
    if (view === "reading") rows.sort((a, b) => b.updated - a.updated);
  }
  const title = query
    ? "검색 결과"
    : view === "all"
      ? folderPath.at(-1) || "내 서재"
      : view === "reading"
        ? "이어서 읽기"
        : "끝까지 읽은 이야기";
  const folderNames = [...folders.keys()].sort((a, b) =>
    a.localeCompare(b, "ko", { numeric: true }),
  );
  const cover = (b) =>
    ["archive", "folder", "epub"].includes(b.kind)
      ? `<img loading="lazy" src="/api/books/${b.id}/pages/${b.cover}" alt="" style="position:absolute;inset:0">`
      : "";
  const crumbs =
    view === "all"
      ? `<nav class="breadcrumbs" aria-label="폴더 경로"><button data-crumb="0">내 서재</button>${folderPath.map((p, i) => `<span>›</span><button data-crumb="${i + 1}">${escape(p.normalize("NFC"))}</button>`).join("")}</nav>`
      : "";
  const chapterView = view === "all" && folderPath.length > 0 && !query;
  const scoped = books.filter(
    (b) => folderPath.every((p, i) => (b.folder || [])[i] === p) && b.available,
  );
  const titleBook = chapterView
    ? [...scoped].sort((a, b) => a.title.normalize("NFC").localeCompare(b.title.normalize("NFC"), "ko", { numeric: true }))[0]
    : null;
  const titleCover = titleBook
    ? `<div class="cover series-cover" role="img" aria-label="${escape(title.normalize("NFC"))} 표지"><span aria-hidden="true">▤</span>${cover(titleBook)}</div>`
    : "";
  const recent = scoped
    .filter((b) => b.updated > 0)
    .sort((a, b) => b.updated - a.updated)[0];
  const resume =
    chapterView && recent
      ? `<section class="resume-reading"><div class="resume-meta"><div class="cover resume-thumb">${cover(recent)}</div><div><span class="eyebrow">이어서 읽기</span><strong>${escape(recent.title.normalize("NFC"))}</strong><small>${recent.finished ? "완독" : Math.round(recent.fraction * 100) + "% 읽음"} · 저장된 위치에서 계속</small></div></div><button class="primary" data-id="${recent.id}">보던 화 바로 읽기 ›</button></section>`
      : "";
  const folderBooks = books.filter((b) => folderPath.every((p, i) => (b.folder || [])[i] === p));
  const resetSeries = chapterView && folderBooks.some((b) => b.updated > 0)
    ? '<button class="reset-progress" id="reset-series" type="button">읽던 기록 초기화</button>' : "";
  const folderMarkup = view === "finished"
    ? finishedFolders
        .map(
          (entry, i) =>
            `<button class="book folderbook" data-finished-folder="${i}"><div class="cover-stack"><div class="cover"><div class="placeholder">${escape(entry.name.normalize("NFC"))}</div>${cover(entry.coverBook)}<span class="badge">완독 · ${entry.items.length}</span><div class="bar"><i style="width:100%"></i></div></div></div><strong>◫ ${escape(entry.name.normalize("NFC"))}</strong><small>${entry.parent ? escape(entry.parent.normalize("NFC")) + " · " : ""}${entry.items.length}개 파일 · 100% 완독</small></button>`,
        )
        .join("")
    : folderNames
        .map((name, i) => {
          const items = folders.get(name),
            b = items[0];
          return `<button class="book folderbook" data-folder="${i}"><div class="cover-stack"><div class="cover"><div class="placeholder">${escape(name.normalize("NFC"))}</div>${cover(b)}<span class="badge">폴더 · ${items.length}</span></div></div><strong>◫ ${escape(name.normalize("NFC"))}</strong><small>${items.length}개 파일 · 열기</small></button>`;
        })
        .join("");
  const folderCount = view === "finished" ? finishedFolders.length : folders.size;
  const countText = folderCount
    ? `${folderCount}개 폴더${rows.length ? " · " + rows.length + (chapterView ? "개 화" : "개 파일") : ""}`
    : `${rows.length}${chapterView ? "개 화" : "개 파일"}`;
  const status = (b) =>
    b.finished
      ? "완독"
      : b.fraction
        ? Math.round(b.fraction * 100) + "% 읽음"
        : "미열람";
  const statusPill = (b) =>
    !b.available
      ? '<span class="status-pill warn">연결 확인</span>'
      : b.finished
        ? '<span class="status-pill ok">완독</span>'
        : b.fraction
          ? `<span class="status-pill info">${Math.round(b.fraction * 100)}% 읽음</span>`
          : '<span class="status-pill neutral">미열람</span>';
  const chapterMarkup = rows
    .map(
      (b, i) =>
        `<div class="chapter-entry"><button class="chapter-row${recent?.id === b.id ? " last-read" : ""}" data-id="${b.id}"><span class="chapter-index">${String(i + 1).padStart(2, "0")}</span><span class="cover chapter-thumb">${cover(b)}</span><span class="chapter-info"><strong>${escape(b.title.normalize("NFC"))}</strong><span class="chapter-sub">${statusPill(b)}${recent?.id === b.id ? '<span class="status-pill info">최근 읽은 화</span>' : ""}</span>${b.fraction ? `<span class="bar"><i style="width:${b.fraction * 100}%"></i></span>` : ""}</span><span class="chapter-arrow" aria-hidden="true">›</span></button>${b.updated > 0 ? `<button class="reset-progress episode-reset" type="button" data-reset-id="${b.id}" aria-label="${escape(b.title)} 읽던 기록 초기화">초기화</button>` : ""}</div>`,
    )
    .join("");
  const gridMarkup = rows
    .map(
      (b) =>
        `<button class="book" data-id="${b.id}"><div class="cover"><div class="placeholder">${escape(b.title.normalize("NFC"))}</div>${cover(b)}<span class="badge">${b.available ? (b.kind === "archive" ? "CBZ / ZIP" : b.kind === "folder" ? "이미지" : b.kind.toUpperCase()) : "연결 확인"}</span>${b.fraction ? `<div class="bar"><i style="width:${b.fraction * 100}%"></i></div>` : ""}</div><strong>${escape(b.title.normalize("NFC"))}</strong><small>${status(b)}</small></button>`,
    )
    .join("");
  $("#content").innerHTML =
    `${crumbs}<div class="titleline${chapterView ? " series-titleline" : ""}"><div class="series-heading">${titleCover}<div><h1>${escape(title.normalize("NFC"))}</h1><p>${countText}</p></div></div><div class="title-actions">${resetSeries}${me.admin ? '<button id="scan" class="pill-btn">↻ 서재 스캔</button>' : ""}</div></div>${resume}${folderMarkup ? `<div class="shelf folder-shelf">${folderMarkup}</div>` : ""}${chapterView ? `<section class="chapter-list" aria-label="화 목록">${chapterMarkup}</section>` : rows.length ? `<div class="shelf">${gridMarkup}</div>` : ""}${!rows.length && !folderCount ? '<div class="empty"><div class="ocean"><img src="logo.png" alt=""></div><h2>표시할 작품이 없습니다</h2><p class="muted">검색어를 지우거나 설정에서 저장소를 확인해 보세요.</p></div>' : ""}`;
  document
    .querySelectorAll(".cover img")
    .forEach((i) => (i.onerror = () => i.remove()));
  document
    .querySelectorAll("[data-id]")
    .forEach((b) => (b.onclick = () => openBook(b.dataset.id)));
  const refreshProgress = async () => { books = await api("/books"); renderHome(); toast("읽던 기록을 초기화했습니다"); };
  document.querySelectorAll("[data-reset-id]").forEach((b) => b.onclick = async () => {
    if (!confirm("이 화의 읽던 기록을 초기화할까요?")) return;
    b.disabled = true;
    try { await api(`/books/${b.dataset.resetId}/progress`, "DELETE"); await refreshProgress(); }
    catch (e) { b.disabled = false; toast(e.message); }
  });
  if (resetSeries) $("#reset-series").onclick = async (e) => {
    if (!confirm(`이 폴더의 ${folderBooks.filter((b) => b.updated > 0).length}개 화 읽던 기록을 모두 초기화할까요?`)) return;
    const button = e.currentTarget;
    button.disabled = true;
    try { await api("/progress/reset", "POST", { ids: folderBooks.map((b) => b.id) }); await refreshProgress(); }
    catch (err) { button.disabled = false; toast(err.message); }
  };
  document.querySelectorAll("[data-finished-folder]").forEach(
    (b) =>
      (b.onclick = () => {
        const entry = finishedFolders[Number(b.dataset.finishedFolder)];
        if (!entry) return;
        view = "all";
        folderPath = [...entry.folder];
        $("#search").value = "";
        renderHome();
        window.scrollTo(0, 0);
      }),
  );
  document.querySelectorAll("[data-folder]").forEach(
    (b) =>
      (b.onclick = () => {
        folderPath.push(folderNames[Number(b.dataset.folder)]);
        renderHome();
        window.scrollTo(0, 0);
      }),
  );
  document.querySelectorAll("[data-crumb]").forEach(
    (b) =>
      (b.onclick = () => {
        folderPath = folderPath.slice(0, Number(b.dataset.crumb));
        $("#search").value = "";
        renderHome();
      }),
  );
  if ($("#scan")) $("#scan").onclick = doScan;
}
async function doScan() {
  const b = $("#scan");
  if (b) {
    b.disabled = true;
    b.textContent = "스캔 중…";
  }
  try {
    const r = await api("/scan", "POST");
    books = await api("/books");
    toast(
      `${r.count}개 작품 확인${r.errors.length ? " · " + r.errors.join(" / ") : ""}`,
    );
    renderHome();
  } catch (e) {
    toast(e.message);
    if (b) {
      b.disabled = false;
      b.textContent = "다시 스캔";
    }
  }
}
function openLicensesDialog() {
  document.querySelector(".license-modal")?.remove();
  const overlay = document.createElement("div");
  overlay.className = "license-modal";
  overlay.setAttribute("role", "dialog");
  overlay.setAttribute("aria-modal", "true");
  overlay.setAttribute("aria-labelledby", "licenseTitle");
  overlay.innerHTML = `<div class="license-dialog card">
    <div class="storage-heading"><h2 id="licenseTitle">오픈소스 라이선스</h2><button type="button" id="closeLicenseModal">닫기</button></div>
    <p class="muted">Kame 웹/서버는 MIT License로 배포되며 아래 오픈소스 컴포넌트를 포함하거나 사용합니다.</p>
    <div class="license-list">
      <div class="license-item"><strong>Kame Server &amp; Web UI</strong><span class="status-pill info">MIT License</span><p>Rust(Axum) 서버, HTML/CSS/JavaScript 뷰어 및 프로젝트 로고 에셋.</p></div>
      <div class="license-item"><strong>PDF.js (Mozilla, v4.10.38)</strong><span class="status-pill info">Apache-2.0</span><p>로컬 번들 PDF 렌더링 엔진. <a href="vendor/PDFJS-LICENSE" target="_blank" rel="noopener">전문 보기 (PDFJS-LICENSE)</a></p></div>
      <div class="license-item"><strong>Rust Crates</strong><span class="status-pill info">MIT / Apache-2.0 / Public Domain</span><p>axum, tokio, tower-http, rusqlite(SQLite Public Domain), serde, argon2, zip, sha2, encoding_rs, walkdir 등.</p></div>
      <div class="license-item"><strong>Docker 런타임 (Debian bookworm-slim)</strong><span class="status-pill neutral">GPL / LGPL / Debian</span><p>컨테이너 이미지에는 외부 명령 실행용 <code>smbclient</code>, <code>bash</code>, <code>curl</code> 등이 포함되며, 각 Debian 패키지의 라이선스 및 소스 제공 조건을 따릅니다.</p></div>
    </div>
  </div>`;
  const close = () => overlay.remove();
  overlay.addEventListener("click", (e) => {
    if (e.target === overlay) close();
  });
  overlay.querySelector("#closeLicenseModal").onclick = close;
  document.body.append(overlay);
}
async function renderSettings() {
  const initial = escape((me.username || "?").slice(0, 1).toUpperCase());
  $("#content").innerHTML =
    `<div class="titleline"><div><h1>설정</h1><p>나에게 맞는 서재와 읽기 환경</p></div></div><div class="settings"><section class="card"><h2>읽기 기본 설정</h2><div class="setting-grid"><div class="setting-block"><span class="setting-block-label">화면 테마</span>${segMarkup("set-theme", [["light", "라이트 · 푸른 하늘"], ["dark", "다크 · 깊은 바다"]], settings.theme)}</div><div class="setting-block"><span class="setting-block-label">페이지 구성</span>${segMarkup("set-spread", [["auto", "자동"], ["single", "한쪽 보기"], ["double", "두쪽 보기"]], settings.spread)}</div><div class="setting-block"><span class="setting-block-label">첫 페이지 보기</span>${segMarkup("set-coverSingle", [["false", "두 쪽부터 시작"], ["true", "첫 페이지 1쪽만 (표지)"]], String(settings.coverSingle === true))}</div><div class="setting-block"><span class="setting-block-label">읽는 방향</span>${segMarkup("set-direction", [["ltr", "왼쪽 → 오른쪽"], ["rtl", "오른쪽 → 왼쪽"]], settings.direction)}</div><div class="setting-block"><span class="setting-block-label">화면 이동 방식</span>${segMarkup("set-transition", [["none", "없음"], ["slide", "슬라이드"], ["curl", "책장 넘김"], ["scroll", "세로 스크롤"]], settings.transition)}</div><div class="setting-block"><span class="setting-block-label">네비바 표시</span>${segMarkup("set-alwaysShowChrome", [["false", "터치 시 표시"], ["true", "상시 표시"]], String(settings.alwaysShowChrome === true))}</div><div class="setting-block"><span class="setting-block-label">줄 간격</span>${segMarkup("set-line", [["1.5", "좁게"], ["1.9", "보통"], ["2.3", "넓게"]], String(settings.line))}</div><div class="setting-block"><label class="setting-block-label" for="set-font">글자 크기 <span class="status-pill info" id="setFontValue">${settings.font}px</span></label><input id="set-font" type="range" min="14" max="32" value="${settings.font}"></div></div></section><section class="card"><div class="storage-heading"><div class="user-pill"><span class="avatar-circle">${initial}</span><strong>내 계정 · ${escape(me.username)}</strong></div><span class="status-pill ${me.admin ? "info" : "neutral"}">${me.admin ? "관리자" : "일반 계정"}</span></div><form id="changePassword" class="row"><input name="current" type="password" placeholder="현재 비밀번호" aria-label="현재 비밀번호" required autocomplete="current-password"><input name="password" type="password" placeholder="새 비밀번호 · 10자 이상" aria-label="새 비밀번호" required minlength="10" autocomplete="new-password"><button>비밀번호 변경</button></form><div class="row"><button id="revoke">모든 기기에서 로그아웃</button><button id="mobileLogout">이 기기에서 로그아웃</button></div></section><div id="adminSettings"></div><section class="card"><h2>정보 · 오픈소스 라이선스</h2><p class="muted">Kame v0.1.0 (MIT License) · PDF.js (Apache-2.0) 및 오픈소스 라이브러리를 사용합니다.</p><div class="row"><button type="button" id="openLicensesSettings">오픈소스 라이선스 보기</button><a class="button" href="vendor/PDFJS-LICENSE" target="_blank" rel="noopener">PDF.js 라이선스 전문</a></div></section></div>`;
  $("#openLicensesSettings").onclick = openLicensesDialog;
  for (const key of ["theme", "spread", "coverSingle", "direction", "transition", "alwaysShowChrome", "line"]) {
    const initialVal = (key === "coverSingle" || key === "alwaysShowChrome") ? String(settings[key] === true) : String(settings[key]);
    bindSegControl($("#set-" + key), initialVal, (val) => {
      settings[key] = (key === "coverSingle" || key === "alwaysShowChrome") ? val === "true" : key === "line" ? Number(val) : val;
      saveSettings();
      if (key === "theme") {
        const tbtn = $("#theme");
        if (tbtn) tbtn.textContent = settings.theme === "dark" ? "☼ 라이트" : "☾ 다크";
      }
    });
  }
  const fontEl = $("#set-font");
  fontEl.oninput = () => ($("#setFontValue").textContent = fontEl.value + "px");
  fontEl.onchange = () => {
    settings.font = Number(fontEl.value);
    saveSettings();
  };
  $("#changePassword").onsubmit = async (e) => {
    e.preventDefault();
    try {
      await api("/password", "PUT", Object.fromEntries(new FormData(e.target)));
      me = null;
      auth(false);
      toast("비밀번호를 변경했습니다. 다시 로그인해 주세요.");
    } catch (e) {
      toast(e.message);
    }
  };
  $("#revoke").onclick = async () => {
    if (!confirm("모든 기기의 로그인을 해제할까요?")) return;
    await api("/sessions", "DELETE");
    me = null;
    auth(false);
  };
  $("#mobileLogout").onclick = async () => {
    await api("/logout", "POST");
    me = null;
    auth(false);
  };
  if (!me.admin) return;
  try {
    const [roots, users] = await Promise.all([
      api("/libraries"),
      api("/users"),
    ]);
    if (!$("#adminSettings")) return;
    $("#adminSettings").className = "settings";
    $("#adminSettings").innerHTML =
      `<section class="card storage-settings"><div class="storage-heading"><div><h2>내 저장소</h2><p class="muted">NAS와 서버에 있는 이야기를 한곳에서 만나세요.</p></div><span class="status-pill info">${roots.length}개 등록</span></div><div class="storage-list">${roots.map((r) => `<article class="storage-item"><span class="storage-icon" aria-hidden="true">◫</span><div class="storage-info"><strong>${escape(r.name || r.path.split('/').filter(Boolean).at(-1) || "저장소")}</strong><span class="path">${escape(r.path)}</span><small>${r.smb ? "SMB · 로컬 사본" : r.source === "settings" ? "설정에서 추가" : "서버 기본 저장소"}${r.smb ? ` · ${escape(r.smb.host)}:${r.smb.port} / ${escape(r.smb.share)} / ${escape(r.smb.subpath)}` : ""}</small>${r.smb ? `<div class="storage-actions"><button type="button" data-smb-refresh="${r.smb.id}">다시 내려받기</button><button type="button" data-smb-remove="${r.smb.id}">연결 해제</button></div>` : ""}</div><span class="status-pill ${r.connected ? "ok" : "warn"}">${r.connected ? (r.smb ? "● 사본 준비됨" : "● 연결됨") : "○ 연결 확인"}</span></article>`).join("")}</div><details class="storage-add"><summary>＋ 저장소 추가</summary><p class="muted">Docker에 연결한 폴더의 <strong>컨테이너 내부 경로</strong>를 입력하세요.</p><form id="newLibrary"><div class="setting-grid"><label>저장소 이름<input name="name" placeholder="예: 만화 서재" maxlength="80" required></label><label>컨테이너 내부 경로<input name="path" placeholder="예: /library/comics" required></label></div><p id="libraryError" class="error" role="alert"></p><button class="primary">저장소 등록</button></form></details><details class="storage-help"><summary>Docker에 폴더를 연결하려면?</summary><p>NAS의 폴더를 Docker의 /library 아래로 연결한 뒤 컨테이너를 다시 시작하세요. 이후 위에서 저장소를 등록하고 서재를 스캔하면 됩니다.</p><pre><code>volumes:\n  - /NAS/만화:/library/comics:ro</code></pre><p><strong>/NAS/만화</strong>는 NAS의 실제 경로, <strong>/library/comics</strong>는 위 입력칸에 넣는 경로입니다. 읽기 전용 연결로 원본 파일을 보호합니다.</p></details><div class="row"><button id="scan" class="primary">↻ 서재 스캔</button><a class="button" href="/api/backup" download>진행도·계정 백업</a></div></section><section class="card"><h2>함께 읽는 사람들</h2><form id="newUser" class="row"><input name="username" placeholder="새 아이디" aria-label="새 아이디" required autocomplete="off"><input name="password" type="password" placeholder="초기 비밀번호 · 10자 이상" aria-label="초기 비밀번호" minlength="10" required autocomplete="new-password"><button class="primary">계정 만들기</button></form>${users.map((u) => `<div class="userrow"><div class="userrow-meta"><span class="avatar-circle">${escape((u.username || "?").slice(0, 1).toUpperCase())}</span><div><strong>${escape(u.username)}</strong> <span class="status-pill ${u.admin ? "info" : u.active ? "ok" : "warn"}">${u.admin ? "관리자" : u.active ? "사용 중" : "사용 중지"}</span></div></div>${u.admin ? "" : `<div><button data-reset="${u.id}">비밀번호 재설정</button> <button data-active="${u.id}" data-value="${!u.active}">${u.active ? "사용 중지" : "활성화"}</button></div>`}</div>`).join("")}</section>`;
    const smbCard = document.createElement("section");
    smbCard.className = "card smb-settings";
    smbCard.innerHTML = `<h2>SMB 저장소 연결</h2><p class="muted">서버의 책을 Kame 데이터 폴더로 내려받습니다. 원본은 변경하지 않습니다. 새 파일은 같은 연결 정보와 비밀번호를 다시 입력해 갱신하세요.</p><div class="smb-steps"><span class="smb-step active" data-step="1">1 · 서버 확인</span><span class="smb-step" data-step="2">2 · 공유폴더 조회</span><span class="smb-step" data-step="3">3 · 저장소 등록</span></div><form id="smbForm">
      <fieldset><legend>1 · 서버 확인</legend><div class="setting-grid"><label>서버 주소<input name="host" required placeholder="192.168.1.10" autocomplete="off"></label><label>포트<input name="port" type="number" min="1" max="65535" value="445" required></label></div><button type="button" id="smbProbe">서버 확인</button></fieldset>
      <fieldset id="smbLogin" hidden><legend>2 · 로그인 및 공유폴더 조회</legend><p class="muted">게스트 연결은 아이디와 비밀번호를 비워 두세요.</p><div class="setting-grid"><label>SMB 아이디<input name="username" autocomplete="off"></label><label>SMB 비밀번호<input name="password" type="password" autocomplete="off"></label></div><button type="button" id="smbShares">공유폴더 불러오기</button></fieldset>
      <fieldset id="smbConnect" hidden><legend>3 · 공유폴더 및 저장소 등록</legend><div class="setting-grid"><label>공유폴더<select name="share" required disabled><option value="">공유폴더를 선택하세요</option></select></label><label>하위 경로 · 선택<input name="subpath" placeholder="만화/완결"></label><label>저장소 표시 이름<input name="name" maxlength="80"></label></div><button type="submit" class="primary">SMB 저장소 연결</button></fieldset><p id="smbStatus" role="status" aria-live="polite"></p></form>`;
    $("#adminSettings").prepend(smbCard);
    const setSmbStep = (step) => {
      smbCard.querySelectorAll("[data-step]").forEach((el) => {
        const n = Number(el.dataset.step);
        el.classList.toggle("done", n < step);
        el.classList.toggle("active", n === step);
      });
    };
    const smbForm = $("#smbForm");
    let smbEpoch = 0;
    let preferredShare = "";
    let previousDefaultName = "";
    const shareSelect = smbForm.elements.share;
    shareSelect.onchange = () => {
      const name = smbForm.elements.name;
      if (!name.value.trim() || name.value === previousDefaultName) name.value = shareSelect.value;
      previousDefaultName = shareSelect.value;
      preferredShare = shareSelect.value;
    };
    const resetSmb = (server) => {
      smbEpoch++;
      if (server) $("#smbLogin").hidden = true;
      $("#smbConnect").hidden = true;
      shareSelect.disabled = true;
      shareSelect.innerHTML = '<option value="">공유폴더를 선택하세요</option>';
      $("#smbStatus").textContent = "";
      setSmbStep(server ? 1 : 2);
    };
    ["host", "port"].forEach(key => smbForm.elements[key].oninput = () => resetSmb(true));
    ["username", "password"].forEach(key => smbForm.elements[key].oninput = () => resetSmb(false));
    async function smbRequest(button, endpoint, onSuccess) {
      const epoch = smbEpoch;
      const value = Object.fromEntries(new FormData(smbForm));
      value.port = Number(value.port);
      button.disabled = true;
      $("#smbStatus").textContent = endpoint === "connect" ? "내려받는 중입니다. 큰 서재는 시간이 걸릴 수 있습니다…" : "확인 중…";
      try {
        const result = await api("/smb/" + endpoint, "POST", value);
        if (epoch === smbEpoch && smbForm.isConnected) await onSuccess(result);
      } catch (error) {
        if (epoch === smbEpoch && smbForm.isConnected) $("#smbStatus").textContent = error.message;
      } finally { button.disabled = false; }
    }
    $("#smbProbe").onclick = () => {
      resetSmb(true);
      smbRequest($("#smbProbe"), "probe", () => {
        $("#smbLogin").hidden = false;
        setSmbStep(2);
        $("#smbStatus").textContent = "서버를 확인했습니다. 로그인 정보를 입력하세요.";
      });
    };
    $("#smbShares").onclick = () => {
      resetSmb(false);
      smbRequest($("#smbShares"), "shares", result => {
        shareSelect.innerHTML = '<option value="">공유폴더를 선택하세요</option>' + result.shares.map(s => `<option value="${escape(s)}">${escape(s)}</option>`).join("");
        shareSelect.disabled = !result.shares.length;
        $("#smbConnect").hidden = !result.shares.length;
        if (result.shares.length) setSmbStep(3);
        if (result.shares.includes(preferredShare)) {
          shareSelect.value = preferredShare;
          shareSelect.onchange();
        }
        $("#smbStatus").textContent = result.shares.length ? "공유폴더 목록에서 선택하세요." : "접근 가능한 공유폴더를 찾지 못했습니다. 계정과 공유 권한을 확인한 뒤 다시 불러오세요.";
      });
    };
    document.querySelectorAll("[data-smb-refresh]").forEach(button => button.onclick = () => {
      const library = roots.find(r => r.smb?.id === button.dataset.smbRefresh);
      if (!library) return;
      resetSmb(true);
      for (const key of ["host", "port", "subpath"]) smbForm.elements[key].value = library.smb[key];
      preferredShare = library.smb.share;
      previousDefaultName = library.smb.share;
      smbForm.elements.name.value = library.name;
      smbForm.elements.username.value = "";
      smbForm.elements.password.value = "";
      smbCard.scrollIntoView({ behavior: "smooth", block: "start" });
      $("#smbStatus").textContent = "서버 확인 후 로그인 정보를 다시 입력하세요. 같은 공유폴더와 하위 경로의 사본을 갱신합니다.";
    });
    smbForm.onsubmit = e => {
      e.preventDefault();
      if ($("#smbConnect").hidden) return;
      smbRequest(smbForm.querySelector('[type="submit"]'), "connect", async () => {
        smbForm.elements.password.value = "";
        await renderSettings();
        toast("SMB 저장소를 연결했습니다. 서재 스캔으로 책을 불러오세요.");
      });
    };
    document.querySelectorAll("[data-smb-remove]").forEach(button => button.onclick = async () => {
      if (!confirm("SMB 연결을 해제할까요? 내려받은 파일과 읽기 기록은 보존됩니다.")) return;
      button.disabled = true;
      try { await api("/smb/" + button.dataset.smbRemove, "DELETE"); await renderSettings(); }
      catch (error) { toast(error.message); button.disabled = false; }
    });

    $("#scan").onclick = doScan;
    $("#newLibrary").onsubmit = async (e) => {
      e.preventDefault();
      const button = e.target.querySelector("button");
      button.disabled = true;
      $("#libraryError").textContent = "";
      try {
        await api("/libraries", "POST", Object.fromEntries(new FormData(e.target)));
        await renderSettings();
        toast("저장소를 등록했습니다. 서재 스캔으로 책을 불러오세요.");
      } catch (error) {
        $("#libraryError").textContent = error.message;
        button.disabled = false;
      }
    };
    $("#newUser").onsubmit = async (e) => {
      e.preventDefault();
      try {
        await api("/users", "POST", Object.fromEntries(new FormData(e.target)));
        toast("계정을 만들었습니다");
        renderSettings();
      } catch (e) {
        toast(e.message);
      }
    };
    document.querySelectorAll("[data-active]").forEach(
      (b) =>
        (b.onclick = async () => {
          try {
            await api("/users/" + b.dataset.active, "PUT", {
              active: b.dataset.value === "true",
            });
            renderSettings();
          } catch (e) {
            toast(e.message);
          }
        }),
    );
    document.querySelectorAll("[data-reset]").forEach(
      (b) =>
        (b.onclick = async () => {
          const p = prompt("새 비밀번호를 입력하세요 · 10자 이상");
          if (!p) return;
          try {
            await api("/users/" + b.dataset.reset, "PUT", { password: p });
            toast("비밀번호를 변경하고 기존 로그인을 해제했습니다");
          } catch (e) {
            toast(e.message);
          }
        }),
    );
  } catch (e) {
    toast(e.message);
  }
}
function pageUrl(i) {
  return `/api/books/${reader.id}/pages/${i}`;
}
async function openBook(id, fromStart = false) {
  cancelPageTransition();
  try {
    const m = await api("/books/" + id);
    if (fromStart) m.position = {};
    if (!m.pages.length) throw Error("읽을 수 있는 이미지나 TXT가 없습니다");
    const savedSolos = Array.isArray(m.position?.soloPages)
      ? m.position.soloPages.map(Number).filter((n) => Number.isInteger(n) && n >= 0)
      : [];
    reader = {
      ...m,
      id,
      folder: Array.isArray(m.folder) ? m.folder : (books.find((b) => b.id === id)?.folder || []),
      item: Number(m.position.item) || 0,
      offset: Number(m.position.offset) || 0,
      text: "",
      pdf: null,
      pdfPage: Number(m.position.pdfPage) || 1,
      soloPages: new Set(savedSolos),
      imageWide: new Map(),
      epoch: 0,
    };
    if (m.kind === "pdf") {
      app.innerHTML = '<div class="loading">PDF를 준비하고 있습니다…</div>';
      try {
        const pdfjs = await import("./vendor/pdf.mjs");
        pdfjs.GlobalWorkerOptions.workerSrc = "/vendor/pdf.worker.mjs";
        reader.pdf = await pdfjs.getDocument(pageUrl(0)).promise;
      } catch {
        throw Error(
          "PDF 엔진이 없습니다. 설치 안내에 따라 PDF.js 파일을 준비해 주세요.",
        );
      }
    }
    reader.item = Math.min(Math.max(reader.item, 0), m.pages.length - 1);
    drawReader();
    await renderPage();
  } catch (e) {
    reader = null;
    home();
    toast(e.message);
  }
}
function spreadLabel() {
  return activeSettings().spread === "auto" ? "자동 배치" : isDouble() ? "두쪽 보기" : "한쪽 보기";
}
function isWideDimensions(width, height) {
  return width > height && height > 0;
}
function isScroll() {
  return activeSettings().transition === "scroll";
}
function isDouble() {
  return (
    activeSettings().spread === "double" ||
    (activeSettings().spread === "auto" && innerWidth > innerHeight)
  );
}
let chromeTimer;
function showReaderChrome(show = true) {
  clearTimeout(chromeTimer);
  const shell = $(".reader");
  if (!shell) return;
  const pinned = activeSettings().alwaysShowChrome === true;
  const visible = pinned ? true : show;
  shell.classList.toggle("chrome-pinned", pinned);
  shell.classList.toggle("chrome-visible", visible);
  for (const bar of shell.querySelectorAll(":scope > header, :scope > footer"))
    bar.inert = !visible;
  if (visible && !pinned)
    chromeTimer = setTimeout(() => {
      if (!$(".reader-panel") && !shell.matches(":active"))
        showReaderChrome(false);
      else showReaderChrome(true);
    }, 3000);
}
function drawReader() {
  cancelPageTransition();
  closeReaderSettings();
  app.innerHTML = `<main class="reader" data-direction="${activeSettings().direction}"><header><button id="back">‹ 서재</button><strong>${escape(reader.title)}</strong><button id="readerSettings">읽기 설정</button></header><div class="canvas" id="canvas"></div><footer><input id="seek" type="range" min="0" max="1000" aria-label="읽기 위치"><div class="row"><div class="controls"><button id="prev">‹ 이전화</button><button id="next">다음화 ›</button><button id="spread">${spreadLabel()}</button><button id="shiftSpread" type="button">짝 맞추기</button><button id="scrollModeToggle" type="button" hidden>페이지로 보기</button></div><span class="counter" id="counter"></span></div></footer></main>`;
  showReaderChrome(false);
  for (const bar of document.querySelectorAll(
    ".reader > header, .reader > footer",
  )) {
    for (const event of ["pointerdown", "pointerup", "input", "focusin"])
      bar.addEventListener(event, () => showReaderChrome(true));
  }
  let pointerStart = null,
    suppressClickUntil = 0;
  const area = $("#canvas");
  area.addEventListener("pointerdown", (e) => {
    if (activeSettings().transition === "scroll" || !e.isPrimary || (e.button !== undefined && e.button !== 0)) return;
    pointerStart = { x: e.clientX, y: e.clientY, id: e.pointerId };
    area.setPointerCapture?.(e.pointerId);
  });
  area.addEventListener("pointermove", (e) => {
    const start = pointerStart;
    if (!start || start.id !== e.pointerId) return;
    const dx = e.clientX - start.x, dy = e.clientY - start.y;
    if (!start.dragging && Math.abs(dx) > 10 && Math.abs(dx) > Math.abs(dy)) {
      start.dragging = true;
      start.sign = dx < 0 ? -1 : 1;
      start.transition = turn(-start.sign * (activeSettings().direction === "rtl" ? -1 : 1), true);
    }
    if (!start.dragging) return;
    e.preventDefault();
    suppressClickUntil = Date.now() + 500;
    scrubPageTransition(start.transition, Math.max(0, dx * start.sign) /
      Math.max(180, area.getBoundingClientRect().width * (isDouble() ? 0.45 : 0.75)));
  });
  const endDrag = (e) => {
    const start = pointerStart;
    if (!start || start.id !== e.pointerId) return;
    pointerStart = null;
    area.releasePointerCapture?.(e.pointerId);
    if (start.dragging || Math.abs(e.clientX - start.x) > 12 || Math.abs(e.clientY - start.y) > 12)
      suppressClickUntil = Date.now() + 500;
    if (start.dragging) {
      const t = start.transition;
      if (t) {
        if (e.type !== "pointercancel") scrubPageTransition(t,
          Math.max(0, (e.clientX - start.x) * start.sign) /
          Math.max(180, area.getBoundingClientRect().width * (isDouble() ? 0.45 : 0.75)));
        settlePageTransition(t, e.type !== "pointercancel" && t.progress >= 0.22);
      }
      else if (e.type !== "pointercancel" && (e.clientX - start.x) * start.sign > 55)
        turn(-start.sign * (activeSettings().direction === "rtl" ? -1 : 1));
    }
  };
  area.addEventListener("pointerup", endDrag);
  area.addEventListener("pointercancel", endDrag);
  area.addEventListener("lostpointercapture", (e) => {
    if (pointerStart?.id === e.pointerId) endDrag({ ...e, pointerId: e.pointerId, type: "pointercancel" });
  });
  area.addEventListener("click", (e) => {
    if (Date.now() < suppressClickUntil || window.getSelection()?.toString())
      return;
    if (isScroll()) {
      if (e.target.closest?.(".scroll-end-nav button")) return;
      showReaderChrome(!$(".reader").classList.contains("chrome-visible"));
      return;
    }
    const media = [
      ...area.querySelectorAll(".imagepage img, .imagepage canvas"),
    ];
    const rects = media.map((el) => el.getBoundingClientRect());
    const inside = rects.some(
      (b) =>
        e.clientX >= b.left &&
        e.clientX <= b.right &&
        e.clientY >= b.top &&
        e.clientY <= b.bottom,
    );
    const bounds = area.getBoundingClientRect();
    const left = rects.length
      ? Math.min(...rects.map((b) => b.left))
      : bounds.left;
    const right = rects.length
      ? Math.max(...rects.map((b) => b.right))
      : bounds.right;
    const x = (e.clientX - left) / (right - left);
    if ((media.length && !inside) || (x >= 0.35 && x <= 0.65)) {
      showReaderChrome(!$(".reader").classList.contains("chrome-visible"));
      return;
    }
    turn((x < 0.5 ? -1 : 1) * (activeSettings().direction === "rtl" ? -1 : 1));
  });
  $("#back").onclick = async () => {
    clearTimeout(chromeTimer);
    reader?.cleanupScroll?.();
    await persist();
    if (reader?.pdf) reader.pdf.destroy();
    reader = null;
    books = await api("/books");
    home();
  };
  $("#prev").disabled = !adjacentChapter(-1);
  $("#next").disabled = !adjacentChapter(1);
  $("#prev").onclick = () => changeChapter(-1);
  $("#next").onclick = () => changeChapter(1);
  $("#spread").onclick = async () => {
    setBookSetting("spread", isDouble() ? "single" : "double");
    await saveSettings();
    $("#spread").textContent = spreadLabel();
    $("#rspread")?._syncSeg?.(activeSettings().spread);
    renderPage();
  };
  $("#shiftSpread").onclick = shiftSpread;
  $("#scrollModeToggle").onclick = async () => {
    const nextMode = reader.lastPagedTransition || (settings.transition !== "scroll" ? settings.transition : "curl");
    setBookSetting("transition", nextMode);
    await saveSettings();
    $("#rtransition")?._syncSeg?.(nextMode);
    renderPage();
  };
  $("#readerSettings").onclick = readerSettings;
  $("#seek").onchange = (e) => {
    const fraction = Number(e.target.value) / 1000;
    if (isScroll() && reader?.scrollGoTo) {
      reader.scrollGoTo(fraction);
      return;
    }
    if (reader.pdf) {
      reader.pdfPage = Math.min(
        reader.pdf.numPages,
        Math.floor(fraction * reader.pdf.numPages) + 1,
      );
    } else {
      const pos = fraction * reader.pages.length;
      reader.item = Math.min(reader.pages.length - 1, Math.floor(pos));
      reader.offset = pos - Math.floor(pos);
    }
    renderPage();
  };
}
// Snapshot only rendered content; PDF canvas pixels are not copied by cloneNode.
let pageTransition = null;
function cancelPageTransition() {
  if (!pageTransition) return;
  const t = pageTransition;
  pageTransition = null;
  clearTimeout(t.timer);
  for (const animation of t.animations) animation.cancel();
  for (const layer of t.layers) layer.remove();
  t.canvas.style.visibility = t.visibility;
  if (t.interactive && !t.committed && reader === t.reader) {
    const epoch = reader.epoch;
    Object.assign(reader, t.original, { epoch });
    renderPage();
  }
}
function contentBounds(canvas) {
  const rects = [...canvas.querySelectorAll(":scope > .imagepage, :scope > .textviewport")]
    .map(node => node.getBoundingClientRect()).filter(r => r.width > 0 && r.height > 0);
  if (!rects.length) return canvas.getBoundingClientRect();
  const left = Math.min(...rects.map(r => r.left)), top = Math.min(...rects.map(r => r.top));
  const right = Math.max(...rects.map(r => r.left + r.width));
  const bottom = Math.max(...rects.map(r => r.top + r.height));
  return { left, top, right, bottom, width: right - left, height: bottom - top };
}
// Keep only the neighboring spreads decoded; failures remain retryable on navigation.
function preloadImage(r, i) {
  r.imageCache ||= new Map();
  if (!r.imageCache.has(i)) {
    const img = new Image();
    img.src = `/api/books/${r.id}/pages/${i}`;
    const ready = img.decode().then(() => {
      r.imageWide ||= new Map();
      r.imageWide.set(i, isWideDimensions(img.naturalWidth, img.naturalHeight));
      return img;
    }).catch(error => {
      r.imageCache.delete(i);
      throw error;
    });
    r.imageCache.set(i, ready);
  }
  return r.imageCache.get(i);
}
function preloadAdjacentSpreads(r) {
  if (r.pdf) return;
  const step = isDouble() ? 2 : 1;
  const keep = new Set();
  for (const start of [Math.max(0, r.item - step), r.item, r.item + (r.imageCount || step)]) {
    for (let i = start; i < start + step && i < r.pages.length; i++) {
      if (r.pages[i]?.kind !== "image") break;
      keep.add(i);
      preloadImage(r, i).catch(() => {});
    }
  }
  for (const i of r.imageCache?.keys() || []) if (!keep.has(i)) r.imageCache.delete(i);
}
function snapshotPage(canvas) {
  const layer = document.createElement("div");
  layer.className = "page-transition-layer";
  layer.setAttribute("aria-hidden", "true");
  layer.inert = true;
  const bounds = contentBounds(canvas);
  Object.assign(layer.style, {
    left: bounds.left + "px",
    top: bounds.top + "px",
    width: bounds.width + "px",
    height: bounds.height + "px",
  });
  for (const node of canvas.querySelectorAll(":scope > .imagepage, :scope > .textviewport")) {
    const copy = node.cloneNode(true);
    copy.removeAttribute("id");
    copy.querySelectorAll("[id]").forEach((el) => el.removeAttribute("id"));
    const origCanvases = node.querySelectorAll("canvas");
    const copyCanvases = copy.querySelectorAll("canvas");
    origCanvases.forEach((origCanvas, idx) => {
      const target = copyCanvases[idx];
      if (!target) return;
      target.width = origCanvas.width;
      target.height = origCanvas.height;
      if (origCanvas.style?.width) target.style.width = origCanvas.style.width;
      if (origCanvas.style?.height) target.style.height = origCanvas.style.height;
      target.getContext("2d").drawImage(origCanvas, 0, 0);
    });
    const rect = node.getBoundingClientRect();
    Object.assign(copy.style, {
      position: "absolute",
      margin: "0",
      left: rect.left - bounds.left + "px",
      top: rect.top - bounds.top + "px",
      width: rect.width + "px",
      height: rect.height + "px",
    });
    layer.append(copy);
  }
  return layer;
}
function beginPageTransition(delta, interactive = false) {
  cancelPageTransition();
  const canvas = $("#canvas");
  if (
    !canvas ||
    !["slide", "curl"].includes(activeSettings().transition) ||
    window.matchMedia("(prefers-reduced-motion: reduce)").matches ||
    !canvas.querySelector(".imagepage, .textviewport")
  )
    return null;
  let outgoing = snapshotPage(canvas);
  outgoing.style.zIndex = "6";
  canvas.parentElement.append(outgoing);
  const sign = (delta > 0 ? -1 : 1) * (activeSettings().direction === "rtl" ? -1 : 1);
  const spread =
    canvas.querySelectorAll(":scope > .imagepage").length === 2 ||
    (isDouble() && !!canvas.querySelector(":scope > .textviewport"));
  const mode = activeSettings().transition;
  const duration = mode === "slide" ? 260 : 340;
  const options = {
    duration,
    easing: interactive ? "linear" : "cubic-bezier(.22,.61,.36,1)",
    fill: "both",
  };
  const layers = [outgoing];
  const animations = [];
  if (mode === "curl" && spread) {
    // A half-width viewport clips the leaf before it rotates; its edge is the spine.
    const leaf = document.createElement("div");
    leaf.className = "page-transition-layer page-transition-leaf";
    leaf.setAttribute("aria-hidden", "true");
    leaf.inert = true;
    const bounds = contentBounds(canvas);
    const pages = [...canvas.querySelectorAll(":scope > .imagepage")]
      .map(node => node.getBoundingClientRect()).sort((a, b) => a.left - b.left);
    const page = pages.length === 2 ? pages[sign < 0 ? 1 : 0] : {
      left: bounds.left + (sign < 0 ? bounds.width / 2 : 0),
      top: bounds.top, width: bounds.width / 2, height: bounds.height,
    };
    const seam = sign < 0 ? page.left : page.left + page.width;
    Object.assign(leaf.style, {
      left: page.left + "px",
      top: page.top + "px",
      width: page.width + "px",
      height: page.height + "px",
      zIndex: "6",
    });
    outgoing.before(leaf);
    leaf.append(outgoing);
    Object.assign(outgoing.style, {
      position: "absolute",
      top: bounds.top - page.top + "px",
      left: bounds.left - page.left + "px",
    });
    const stable = document.createElement("div");
    stable.className = "page-transition-layer";
    Object.assign(stable.style, {
      left: bounds.left + "px",
      top: bounds.top + "px",
      width: bounds.width + "px",
      height: bounds.height + "px",
      zIndex: "5",
      clipPath: sign < 0 ? `inset(0 ${bounds.left + bounds.width - seam}px 0 0)` : `inset(0 0 0 ${seam - bounds.left}px)`,
    });
    // A second lightweight snapshot of the old leaf preserves the stationary half.
    for (const child of [...outgoing.children]) stable.append(child.cloneNode(true));
    // cloneNode does not copy PDF canvas pixels.
    const originals = outgoing.querySelectorAll("canvas");
    stable
      .querySelectorAll("canvas")
      .forEach((copy, i) => copy.getContext("2d").drawImage(originals[i], 0, 0));
    leaf.before(stable);
    layers.push(leaf, stable);
    animations.push(
      stable.animate([{ opacity: 1 }, { offset: 0.5, opacity: 1 }, { opacity: 0 }], options),
    );
    outgoing = leaf;
  }
  if (mode === "slide") {
    animations.push(
      outgoing.animate(
        [{ transform: "translate3d(0,0,0)" }, { transform: `translate3d(${sign * 100}%,0,0)` }],
        options,
      ),
    );
  } else {
    outgoing.classList.add("page-transition-curl");
    outgoing.style.transformOrigin = sign < 0 ? "left center" : "right center";
    outgoing.style.setProperty("--fold-direction", sign < 0 ? "to right" : "to left");
    animations.push(
      outgoing.animate(
        [
          {
            transform: "perspective(1800px) rotateY(0deg) scaleX(1)",
            filter: "brightness(1)",
            boxShadow: "0 0 0 rgba(0,0,0,0)",
            opacity: 1,
          },
          {
            offset: 0.55,
            transform: `perspective(1800px) rotateY(${sign * 68}deg) scaleX(.9)`,
            filter: "brightness(.82)",
            boxShadow: `${sign * 28}px 0 36px rgba(0,0,0,.38)`,
            opacity: 1,
          },
          {
            transform: `perspective(1800px) rotateY(${sign * 115}deg) scaleX(.72)`,
            filter: "brightness(.68)",
            boxShadow: `${sign * 8}px 0 18px rgba(0,0,0,.18)`,
            opacity: 0,
          },
        ],
        options,
      ),
    );
  }
  {
    for (const animation of animations) {
      animation.pause();
      animation.currentTime = 0;
    }
  }
  const t = {
    canvas,
    interactive,
    reader: interactive ? reader : null,
    original: interactive ? { ...reader } : null,
    progress: 0,
    spread,
    duration,
    options,
    visibility: canvas.style.visibility,
    layers,
    animations,
    mode,
    sign,
  };
  pageTransition = t;
  return t;
}
function finishPageTransition(t) {
  if (!t || pageTransition !== t) return;
  const incoming = snapshotPage(t.canvas);
  incoming.style.zIndex = "4";
  t.canvas.parentElement.append(incoming);
  t.layers.splice(1, 0, incoming);
  if (t.mode === "slide") {
    const incomingAnim = incoming.animate(
      [{ transform: `translate3d(${-t.sign * 100}%,0,0)` }, { transform: "translate3d(0,0,0)" }],
      t.options,
    );
    if (t.interactive) {
      incomingAnim.pause();
      incomingAnim.currentTime = t.progress * t.duration;
    }
    t.animations.push(incomingAnim);
  }
  t.ready = true;
  if (t.interactive) {
    scrubPageTransition(t, t.progress);
    if (t.release !== undefined) settlePageTransition(t, t.release);
  } else {
    for (const animation of t.animations) {
      animation.currentTime = 0;
      animation.play();
    }
    t.timer = setTimeout(() => {
      if (pageTransition === t) cancelPageTransition();
    }, t.duration);
  }
}
function scrubPageTransition(t, progress) {
  if (!t || pageTransition !== t || t.release !== undefined) return;
  t.progress = Math.min(1, Math.max(0, progress));
  if (t.ready) for (const animation of t.animations) animation.currentTime = t.progress * t.duration;
}
function settlePageTransition(t, commit) {
  if (!t || pageTransition !== t) return;
  t.release = commit;
  if (!t.ready) return;
  t.committed = commit;
  if (commit) scheduleSave();
  const remaining = t.duration * (commit ? 1 - t.progress : t.progress);
  for (const animation of t.animations) {
    animation.currentTime = t.progress * t.duration;
    animation.playbackRate = commit ? 1 : -1;
    animation.play();
  }
  t.timer = setTimeout(() => {
    if (pageTransition === t) cancelPageTransition();
  }, Math.max(1, remaining));
}
function buildScrollTextParagraphs(flow, text) {
  let offset = 0;
  for (const para of text.split("\n")) {
    const p = document.createElement("p");
    if (!para) {
      p.textContent = " ";
      offset++;
      flow.append(p);
      continue;
    }
    for (let i = 0; i < para.length; i += 80) {
      const span = document.createElement("span");
      span.dataset.offset = offset + i;
      span.textContent = para.slice(i, i + 80);
      p.append(span);
    }
    offset += para.length + 1;
    flow.append(p);
  }
}
async function renderScrollMode(r, epoch, c) {
  cancelPageTransition();
  c.className = "canvas scroll-mode";
  c.innerHTML = '<div class="scroll-viewport" id="scrollViewport"><div class="scroll-stack" id="scrollStack"></div></div>';
  const vp = $("#scrollViewport"),
    stack = $("#scrollStack");
  let disposed = false;
  let observer = null;
  let scrollRaf = 0;
  let userScrolled = false;
  r._lastScrollWidth = vp.clientWidth;
  r.scrollAtBottom = false;

  const markUserScroll = () => { userScrolled = true; };
  vp.addEventListener("wheel", markUserScroll, { passive: true });
  vp.addEventListener("touchmove", markUserScroll, { passive: true });
  vp.addEventListener("pointerdown", markUserScroll, { passive: true });

  r.cleanupScroll = () => {
    disposed = true;
    cancelAnimationFrame(scrollRaf);
    observer?.disconnect();
    observer = null;
    vp.removeEventListener("wheel", markUserScroll);
    vp.removeEventListener("touchmove", markUserScroll);
    vp.removeEventListener("pointerdown", markUserScroll);
  };

  const appendEndNav = () => {
    const prev = adjacentChapter(-1),
      next = adjacentChapter(1);
    const nav = document.createElement("div");
    nav.className = "scroll-end-nav";
    nav.innerHTML = `<span>${next ? `다음 화: ${escape(next.title)}` : "이 작품의 마지막 화입니다"}</span><div class="scroll-end-actions">${prev ? '<button id="scrollPrevChapter">‹ 이전화</button>' : ""}${next ? '<button id="scrollNextChapter" class="primary">다음화 ›</button>' : '<button id="scrollBackLibrary" class="primary">서재로</button>'}</div>`;
    stack.append(nav);
    const prevBtn = nav.querySelector("#scrollPrevChapter");
    if (prevBtn) prevBtn.onclick = () => changeChapter(-1);
    const nextBtn = nav.querySelector("#scrollNextChapter");
    if (nextBtn) nextBtn.onclick = () => changeChapter(1);
    const libBtn = nav.querySelector("#scrollBackLibrary");
    if (libBtn) libBtn.onclick = () => $("#back")?.click();
  };

  const computeBottom = () =>
    vp.scrollHeight <= vp.clientHeight + 4 ||
    vp.scrollTop + vp.clientHeight >= vp.scrollHeight - 24;

  if (r.pdf) {
    const list = document.createElement("div");
    list.className = "scroll-pdf-list";
    stack.append(list);
    const slots = [];
    const rendered = new Set();
    const rendering = new Set();
    for (let p = 1; p <= r.pdf.numPages; p++) {
      const slot = document.createElement("div");
      slot.className = "scroll-pdf-page";
      slot.dataset.pdfPage = String(p);
      slot.innerHTML = `<div class="scroll-page-placeholder">${p} / ${r.pdf.numPages}쪽</div>`;
      list.append(slot);
      slots.push(slot);
    }
    appendEndNav();

    const renderPdfSlot = async (pageNum) => {
      if (disposed || reader !== r || r.epoch !== epoch) return;
      if (rendered.has(pageNum) || rendering.has(pageNum)) return;
      const slot = slots[pageNum - 1];
      if (!slot) return;
      rendering.add(pageNum);
      try {
        const page = await r.pdf.getPage(pageNum);
        if (disposed || reader !== r || r.epoch !== epoch) return;
        const v1 = page.getViewport({ scale: 1 });
        r.pdfWide ||= new Map();
        r.pdfWide.set(pageNum, isWideDimensions(v1.width, v1.height));
        const targetWidth = Math.max(240, list.clientWidth || Math.min(vp.clientWidth - 24, 876));
        const scale = (targetWidth / v1.width) * Math.min(devicePixelRatio, 2);
        const viewport = page.getViewport({ scale: Math.max(0.2, scale) });
        const canvas = document.createElement("canvas");
        canvas.width = viewport.width;
        canvas.height = viewport.height;
        await page.render({ canvasContext: canvas.getContext("2d"), viewport }).promise;
        if (disposed || reader !== r || r.epoch !== epoch) return;
        slot.innerHTML = "";
        slot.append(canvas);
        slot.classList.add("rendered");
        rendered.add(pageNum);
        if (!userScrolled && pageNum < r.pdfPage && slots[r.pdfPage - 1]) {
          vp.scrollTop = Math.max(0, slots[r.pdfPage - 1].offsetTop - 12);
        }
      } catch {
        if (!disposed && reader === r && r.epoch === epoch) {
          slot.innerHTML = `<div class="scroll-page-placeholder">${pageNum}쪽을 불러올 수 없습니다</div>`;
        }
      } finally {
        rendering.delete(pageNum);
      }
    };

    if (typeof IntersectionObserver !== "undefined") {
      observer = new IntersectionObserver(
        (entries) => {
          for (const entry of entries) {
            if (!entry.isIntersecting) continue;
            const p = Number(entry.target.dataset.pdfPage);
            if (p) renderPdfSlot(p);
          }
        },
        { root: vp, rootMargin: "700px 0px" },
      );
      slots.forEach((s) => observer.observe(s));
    }

    await renderPdfSlot(r.pdfPage);
    if (r.pdfPage + 1 <= r.pdf.numPages) renderPdfSlot(r.pdfPage + 1);
    if (disposed || reader !== r || r.epoch !== epoch) return;

    await new Promise(requestAnimationFrame);
    if (disposed || reader !== r || r.epoch !== epoch) return;
    if (slots[r.pdfPage - 1]) vp.scrollTop = Math.max(0, slots[r.pdfPage - 1].offsetTop - 12);

    const syncPdf = () => {
      if (disposed || reader !== r || r.epoch !== epoch) return;
      const probe = vp.scrollTop + vp.clientHeight * 0.3;
      let active = 1;
      for (const s of slots) {
        if (s.offsetTop <= probe) active = Number(s.dataset.pdfPage);
        else break;
      }
      r.pdfPage = Math.min(r.pdf.numPages, Math.max(1, active));
      r.scrollAtBottom = computeBottom();
      updateCounter();
      scheduleSave();
    };
    vp.addEventListener("scroll", () => {
      cancelAnimationFrame(scrollRaf);
      scrollRaf = requestAnimationFrame(syncPdf);
    }, { passive: true });
    r.scrollGoTo = (frac) => {
      userScrolled = true;
      const page = Math.min(r.pdf.numPages, Math.max(1, Math.floor(frac * r.pdf.numPages) + 1));
      r.pdfPage = page;
      r.scrollAtBottom = frac >= 0.995;
      if (frac >= 0.995) vp.scrollTop = Math.max(0, vp.scrollHeight - vp.clientHeight);
      else if (slots[page - 1]) vp.scrollTop = Math.max(0, slots[page - 1].offsetTop - 12);
      renderPdfSlot(page);
      updateCounter();
      scheduleSave();
    };
    r.scrollAtBottom = computeBottom();
    updateCounter();
    scheduleSave();
    return;
  }

  if (r.pages.length === 1 && r.pages[0]?.kind === "text") {
    const response = await fetch(pageUrl(0));
    if (!response.ok) throw Error("텍스트를 불러올 수 없습니다");
    const text = await response.text();
    if (disposed || reader !== r || r.epoch !== epoch) return;
    r.text = text;
    const flow = document.createElement("article");
    flow.className = "textflow scroll-textflow";
    flow.id = "textflow";
    flow.style.fontSize = activeSettings().font + "px";
    flow.style.lineHeight = activeSettings().line;
    buildScrollTextParagraphs(flow, text);
    stack.append(flow);
    appendEndNav();

    await new Promise(requestAnimationFrame);
    if (disposed || reader !== r || r.epoch !== epoch) return;

    const spans = [...flow.querySelectorAll("span")];
    const maxInit = Math.max(0, vp.scrollHeight - vp.clientHeight);
    if (r.offset >= 0.995) {
      vp.scrollTop = maxInit;
    } else if (r.offset > 0 && spans.length) {
      const target = r.offset * text.length;
      const anchor = spans.findLast((s) => Number(s.dataset.offset) <= target) || spans[0];
      if (anchor) vp.scrollTop = Math.max(0, anchor.offsetTop - 24);
    }

    const updateTextMetrics = (shouldSave = false) => {
      if (disposed || reader !== r || r.epoch !== epoch) return;
      const maxScroll = Math.max(0, vp.scrollHeight - vp.clientHeight);
      r.scrollAtBottom = computeBottom();
      if (maxScroll <= 4 || r.scrollAtBottom) {
        r.scrollFrac = 1;
        r.offset = r.text.length ? (maxScroll <= 4 ? 1 : 0.999) : 0;
      } else {
        r.scrollFrac = Math.min(0.999, Math.max(0, vp.scrollTop / maxScroll));
        if (vp.scrollTop <= 8 || !spans.length) {
          r.offset = 0;
        } else {
          const probe = vp.scrollTop + 24;
          const visible = spans.find((s) => s.offsetTop + s.offsetHeight >= probe) || spans[spans.length - 1];
          r.offset = Math.min(0.999, Math.max(0, Number(visible.dataset.offset) / Math.max(1, r.text.length)));
        }
      }
      updateCounter();
      if (shouldSave) scheduleSave();
    };
    r.syncScrollAnchor = () => updateTextMetrics(false);
    vp.addEventListener("scroll", () => {
      cancelAnimationFrame(scrollRaf);
      scrollRaf = requestAnimationFrame(() => updateTextMetrics(true));
    }, { passive: true });
    r.scrollGoTo = (frac) => {
      userScrolled = true;
      const maxScroll = Math.max(0, vp.scrollHeight - vp.clientHeight);
      vp.scrollTop = Math.max(0, Math.min(1, frac) * maxScroll);
      updateTextMetrics(true);
    };
    updateTextMetrics(true);
    return;
  }

  // Multi-item images or mixed TXT+image stream
  const slots = [];
  const loadedText = new Set();
  const loadingText = new Set();

  const loadTextSlot = async (idx) => {
    if (disposed || reader !== r || r.epoch !== epoch) return;
    if (loadedText.has(idx) || loadingText.has(idx)) return;
    const slot = slots[idx];
    const flow = slot?.querySelector("article");
    if (!flow) return;
    loadingText.add(idx);
    try {
      const res = await fetch(pageUrl(idx));
      if (!res.ok) throw Error("텍스트를 불러올 수 없습니다");
      const text = await res.text();
      if (disposed || reader !== r || r.epoch !== epoch) return;
      flow.innerHTML = "";
      buildScrollTextParagraphs(flow, text);
      loadedText.add(idx);
      if (!userScrolled && idx < r.item && slots[r.item]) {
        vp.scrollTop = Math.max(0, slots[r.item].offsetTop);
      }
    } catch {
      if (!disposed && reader === r && r.epoch === epoch) {
        flow.innerHTML = '<div class="scroll-page-placeholder">텍스트를 불러올 수 없습니다</div>';
      }
    } finally {
      loadingText.delete(idx);
    }
  };

  r.pages.forEach((p, idx) => {
    const slot = document.createElement("div");
    slot.dataset.index = String(idx);
    if (p.kind === "text") {
      slot.className = "scroll-item scroll-text-item";
      const flow = document.createElement("article");
      flow.className = "textflow scroll-textflow";
      flow.style.fontSize = activeSettings().font + "px";
      flow.style.lineHeight = activeSettings().line;
      flow.innerHTML = '<div class="scroll-page-placeholder">텍스트를 불러오는 중…</div>';
      slot.append(flow);
    } else {
      slot.className = "scroll-item scroll-image";
      const img = document.createElement("img");
      img.draggable = false;
      img.alt = p.name || "";
      img.loading = Math.abs(idx - r.item) <= 3 ? "eager" : "lazy";
      img.onload = () => {
        if (disposed || reader !== r || r.epoch !== epoch) return;
        slot.classList.add("loaded");
        r.imageWide ||= new Map();
        r.imageWide.set(idx, isWideDimensions(img.naturalWidth, img.naturalHeight));
        if (!userScrolled && idx < r.item && slots[r.item]) {
          vp.scrollTop = Math.max(0, slots[r.item].offsetTop);
        }
      };
      img.onerror = () => {
        if (disposed || reader !== r || r.epoch !== epoch) return;
        slot.classList.add("loaded");
        toast("페이지를 읽을 수 없습니다. 저장소 연결을 확인해 주세요.");
      };
      img.src = pageUrl(idx);
      slot.append(img);
    }
    stack.append(slot);
    slots.push(slot);
  });
  appendEndNav();

  if (typeof IntersectionObserver !== "undefined") {
    observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          const idx = Number(entry.target.dataset.index);
          if (r.pages[idx]?.kind === "text") loadTextSlot(idx);
        }
      },
      { root: vp, rootMargin: "700px 0px" },
    );
    slots.forEach((s, idx) => {
      if (r.pages[idx]?.kind === "text") observer.observe(s);
    });
  }

  for (let i = Math.max(0, r.item - 1); i <= Math.min(r.pages.length - 1, r.item + 1); i++) {
    if (r.pages[i]?.kind === "text") loadTextSlot(i);
  }

  await new Promise(requestAnimationFrame);
  if (disposed || reader !== r || r.epoch !== epoch) return;
  if (slots[r.item]) vp.scrollTop = Math.max(0, slots[r.item].offsetTop);

  const syncMulti = () => {
    if (disposed || reader !== r || r.epoch !== epoch) return;
    const probe = vp.scrollTop + vp.clientHeight * 0.35;
    let active = 0;
    for (const s of slots) {
      if (s.offsetTop <= probe) active = Number(s.dataset.index);
      else break;
    }
    r.item = Math.min(r.pages.length - 1, Math.max(0, active));
    r.offset = 0;
    r.scrollAtBottom = computeBottom();
    updateCounter();
    scheduleSave();
  };
  vp.addEventListener("scroll", () => {
    cancelAnimationFrame(scrollRaf);
    scrollRaf = requestAnimationFrame(syncMulti);
  }, { passive: true });
  r.scrollGoTo = (frac) => {
    userScrolled = true;
    const idx = Math.min(r.pages.length - 1, Math.max(0, Math.floor(frac * r.pages.length)));
    r.item = idx;
    r.offset = 0;
    r.scrollAtBottom = frac >= 0.995;
    if (frac >= 0.995) vp.scrollTop = Math.max(0, vp.scrollHeight - vp.clientHeight);
    else if (slots[idx]) vp.scrollTop = Math.max(0, slots[idx].offsetTop);
    if (r.pages[idx]?.kind === "text") loadTextSlot(idx);
    updateCounter();
    scheduleSave();
  };
  r.scrollAtBottom = computeBottom();
  updateCounter();
  scheduleSave();
}
async function renderPage(transition = null) {
  if (!transition) cancelPageTransition();
  if (!reader) return;
  const r = reader,
    epoch = ++r.epoch;
  r.cleanupScroll?.();
  r.cleanupScroll = null;
  r.scrollGoTo = null;
  r.syncScrollAnchor = null;
  if (activeSettings().transition !== "scroll") {
    r.lastPagedTransition = activeSettings().transition;
  }
  const c = $("#canvas");
  if (!c) return;
  if (isScroll()) {
    try {
      await renderScrollMode(r, epoch, c);
    } catch (e) {
      if (reader === r && r.epoch === epoch) {
        c.innerHTML = `<p class="error">${escape(e.message)}</p>`;
        toast(e.message);
      }
    }
    return;
  }
  if (!transition) c.innerHTML = '<div class="loading">페이지를 불러오는 중…</div>';
  try {
    if (r.pdf) {
      c.className = "canvas images";
      c.innerHTML = "";
      r.pdfWide ||= new Map();
      const p1 = await r.pdf.getPage(r.pdfPage);
      if (reader !== r || r.epoch !== epoch) return;
      const v1 = p1.getViewport({ scale: 1 });
      const wide1 = isWideDimensions(v1.width, v1.height);
      r.pdfWide.set(r.pdfPage, wide1);
      const pages = [p1];
      if (isDouble() && !wide1 && !isSoloIndex(r, r.pdfPage - 1) && r.pdfPage + 1 <= r.pdf.numPages) {
        const p2 = await r.pdf.getPage(r.pdfPage + 1);
        if (reader !== r || r.epoch !== epoch) return;
        const v2 = p2.getViewport({ scale: 1 });
        const wide2 = isWideDimensions(v2.width, v2.height);
        r.pdfWide.set(r.pdfPage + 1, wide2);
        if (!wide2) pages.push(p2);
      }
      r.pdfCount = pages.length;
      for (const p of pages) {
        const wrap = document.createElement("div");
        wrap.className = "imagepage";
        const canvas = document.createElement("canvas");
        wrap.append(canvas);
        c.append(wrap);
        const v = p.getViewport({ scale: 1 });
        const scale = Math.min(
          c.clientWidth / r.pdfCount / v.width,
          c.clientHeight / v.height,
        );
        const viewport = p.getViewport({
          scale: Math.max(0.1, scale) * Math.min(devicePixelRatio, 2),
        });
        canvas.width = viewport.width;
        canvas.height = viewport.height;
        await p.render({ canvasContext: canvas.getContext("2d"), viewport })
          .promise;
      }
    } else if (r.pages[r.item]?.kind === "text") {
      const response = await fetch(pageUrl(r.item));
      if (!response.ok) throw Error("텍스트를 불러올 수 없습니다");
      const text = await response.text();
      if (reader !== r || r.epoch !== epoch) return;
      r.text = text;
      c.className = "canvas";
      c.innerHTML =
        '<div class="textviewport"><article class="textflow" id="textflow"></article></div>';
      const flow = $("#textflow"),
        viewport = c.querySelector(".textviewport");
      flow.style.fontSize = activeSettings().font + "px";
      flow.style.lineHeight = activeSettings().line;
      const columns = isDouble() ? 2 : 1;
      const cw = (viewport.clientWidth - 40 * (columns - 1)) / columns;
      flow.style.columnWidth = cw + "px";
      flow.style.width = viewport.clientWidth + "px"; // Chunks provide a stable text anchor even when font size and viewport change.
      let offset = 0;
      for (const para of text.split("\n")) {
        const p = document.createElement("p");
        if (!para) {
          p.textContent = " ";
          offset++;
          flow.append(p);
          continue;
        }
        for (let i = 0; i < para.length; i += 80) {
          const span = document.createElement("span");
          span.dataset.offset = offset + i;
          span.textContent = para.slice(i, i + 80);
          p.append(span);
        }
        offset += para.length + 1;
        flow.append(p);
      }
      await new Promise(requestAnimationFrame);
      if (reader !== r || r.epoch !== epoch) return;
      const target = r.offset * text.length;
      const spans = [...flow.querySelectorAll("span")];
      const anchor =
        spans.findLast((s) => Number(s.dataset.offset) <= target) || spans[0];
      const step = (cw + 40) * columns;
      r.textStep = step;
      r.textTotal = Math.max(1, Math.ceil((flow.scrollWidth + 40) / step));
      const x = anchor
        ? anchor.getBoundingClientRect().left -
          flow.getBoundingClientRect().left
        : 0;
      r.textPage = Math.min(r.textTotal - 1, Math.max(0, Math.floor(x / step)));
      flow.style.transform = `translateX(${-r.textPage * step}px)`;
    } else {
      c.className = "canvas images";
      const img0 = await preloadImage(r, r.item);
      if (reader !== r || r.epoch !== epoch) return;
      r.imageWide ||= new Map();
      r.imageWide.set(r.item, isWideDimensions(img0.naturalWidth, img0.naturalHeight));
      let count = 1;
      if (isDouble() && !isSoloIndex(r, r.item) && r.pages[r.item + 1]?.kind === "image" &&
          !isWideDimensions(img0.naturalWidth, img0.naturalHeight)) {
        const img1 = await preloadImage(r, r.item + 1);
        if (reader !== r || r.epoch !== epoch) return;
        const wide1 = isWideDimensions(img1.naturalWidth, img1.naturalHeight);
        r.imageWide.set(r.item + 1, wide1);
        count = wide1 ? 1 : 2;
      }
      r.imageCount = count;
      if (reader !== r || r.epoch !== epoch) return;
      c.innerHTML = Array.from(
        { length: count },
        (_, j) =>
          `<div class="imagepage"><img draggable="false" src="${pageUrl(r.item + j)}" alt="${escape(r.pages[r.item + j]?.name)}"></div>`,
      ).join("");
      c.querySelectorAll("img").forEach(
        (i) =>
          (i.onerror = () =>
            toast("페이지를 읽을 수 없습니다. 저장소 연결을 확인해 주세요.")),
      );
    }
    if (reader !== r || r.epoch !== epoch) return;
    if (c.classList.contains("images")) {
      await Promise.all(
        [...c.querySelectorAll("img")].map((img) => img.decode()),
      );
      if (reader !== r || r.epoch !== epoch) return;
      fitMedia(c);
    }
    preloadAdjacentSpreads(r);
    finishPageTransition(transition);
    updateCounter();
    scheduleSave();
  } catch (e) {
    if (reader === r && r.epoch === epoch) {
      cancelPageTransition();
      c.innerHTML = `<p class="error">${escape(e.message)}</p>`;
      toast(e.message);
    }
  }
}
function fitMedia(container) {
  const media = [
    ...container.querySelectorAll(".imagepage img, .imagepage canvas"),
  ];
  const ratios = media.map(
    (el) => (el.naturalWidth || el.width) / (el.naturalHeight || el.height),
  );
  const total = ratios.reduce((a, b) => a + b, 0);
  if (!total) return;
  const height = Math.min(container.clientHeight, container.clientWidth / total);
  media.forEach((el, i) => {
    el.style.width = `${height * ratios[i]}px`;
    el.style.height = `${height}px`;
    el.parentElement.style.width = `${height * ratios[i]}px`;
    el.parentElement.style.height = `${height}px`;
  });
}
function syncTextAnchor() {
  if (!reader) return;
  if (reader.syncScrollAnchor) {
    reader.syncScrollAnchor();
    return;
  }
  if (!reader.text || !$("#textflow")) return;
  const f = $("#textflow"),
    vp = f.parentElement.getBoundingClientRect();
  const spans = [...f.querySelectorAll("span")];
  const s = spans.find((s) => {
    const b = s.getBoundingClientRect();
    return b.right > vp.left + 2 && b.left < vp.right && b.bottom > vp.top;
  });
  reader.offset = s
    ? Number(s.dataset.offset) / Math.max(1, reader.text.length)
    : 0;
}
let changingChapter = false;
function isSoloIndex(r, idx) {
  if (!r || idx < 0) return false;
  const toggled = r.soloPages?.has(idx) === true;
  return idx === 0 ? (activeSettings().coverSingle === true) !== toggled : toggled;
}
function toggleSoloIndex(r, idx) {
  if (!r) return;
  r.soloPages ||= new Set();
  if (r.soloPages.has(idx)) r.soloPages.delete(idx);
  else r.soloPages.add(idx);
}
function spreadCountFor(r, idx, total, wideMap, doublePage, canPairAt) {
  if (!doublePage || idx < 0 || idx >= total) return 1;
  if (isSoloIndex(r, idx) || wideMap?.get(idx)) return 1;
  if (idx + 1 < total && canPairAt(idx + 1) && !wideMap?.get(idx + 1)) return 2;
  return 1;
}
function previousSpreadIndex(r, idx, total, wideMap, doublePage, canPairAt) {
  if (idx <= 0) return 0;
  if (!doublePage) return idx - 1;
  for (let i = 0; i < idx; i++) {
    if (!wideMap?.has(i)) return idx - 1;
  }
  let prev = 0, cur = 0;
  while (cur < idx) {
    prev = cur;
    cur += spreadCountFor(r, cur, total, wideMap, true, canPairAt);
  }
  return prev;
}
function shiftSpread() {
  if (!reader || changingChapter) return;
  const r = reader;
  if (!isDouble() || (!r.pdf && r.pages[r.item]?.kind === "text")) return;
  const idx = r.pdf ? r.pdfPage - 1 : r.item;
  const total = r.pdf ? r.pdf.numPages : r.pages.length;
  const count = r.pdf ? r.pdfCount || 1 : r.imageCount || 1;
  if (count === 2) {
    toggleSoloIndex(r, idx);
    if (idx + 1 < total) {
      if (r.pdf) r.pdfPage = idx + 2;
      else { r.item = idx + 1; r.offset = 0; }
    }
    renderPage();
    return;
  }
  const wideCurrent = r.pdf ? r.pdfWide?.get(idx + 1) : r.imageWide?.get(idx);
  if (!wideCurrent && isSoloIndex(r, idx)) {
    toggleSoloIndex(r, idx);
    renderPage();
    return;
  }
  toast("단독 페이지라 짝을 바꿀 수 없습니다");
}
function adjacentChapter(delta) {
  const current = books.find((b) => b.id === reader?.id);
  if (!current) return null;
  const folder = JSON.stringify(current.folder || []);
  const chapters = books.filter((b) => b.available && JSON.stringify(b.folder || []) === folder)
    .sort((a, b) => a.title.normalize("NFC").localeCompare(b.title.normalize("NFC"), "ko", { numeric: true }));
  const index = chapters.findIndex((b) => b.id === current.id);
  return index < 0 ? null : chapters[index + delta] || null;
}
async function changeChapter(delta) {
  if (!reader || changingChapter) return;
  const next = adjacentChapter(delta);
  if (!next) { toast(delta > 0 ? "이 작품의 마지막 화입니다" : "이 작품의 첫 화입니다"); return; }
  changingChapter = true;
  try {
    reader.cleanupScroll?.();
    await persist();
    clearTimeout(chromeTimer);
    if (reader.pdf) await reader.pdf.destroy();
    await openBook(next.id, true);
  } finally { changingChapter = false; }
}
function turn(delta, interactive = false) {
  if (!reader || changingChapter) return;
  cancelPageTransition();
  const r = reader;
  if (r.pdf) {
    const pdfCount = r.pdfCount || (isDouble() ? 2 : 1);
    if (interactive && delta < 0 && r.pdfPage === 1) return;
    if (delta > 0 && r.pdfPage + (pdfCount - 1) >= r.pdf.numPages) {
      if (!interactive) changeChapter(1);
      return;
    }
    const transition = beginPageTransition(delta, interactive);
    if (interactive && !transition) return;
    if (delta > 0) {
      r.pdfPage = Math.min(r.pdf.numPages, r.pdfPage + pdfCount);
    } else if (!isDouble()) {
      r.pdfPage = Math.max(1, r.pdfPage - 1);
    } else {
      let allKnown = r.pdfPage > 1;
      for (let p = 1; p < r.pdfPage; p++) {
        if (!r.pdfWide?.has(p)) { allKnown = false; break; }
      }
      if (allKnown) {
        let prev = 0, cur = 0;
        while (cur < r.pdfPage - 1) {
          prev = cur;
          cur += (!isSoloIndex(r, cur) && !r.pdfWide?.get(cur + 1) && cur + 1 < r.pdf.numPages && !r.pdfWide?.get(cur + 2)) ? 2 : 1;
        }
        r.pdfPage = prev + 1;
      } else {
        const step = r.pdfPage <= 2 ? 1 :
          (r.pdfWide?.get(r.pdfPage - 1) || r.pdfWide?.get(r.pdfPage - 2) || isSoloIndex(r, r.pdfPage - 2) ? 1 : 2);
        r.pdfPage = Math.max(1, r.pdfPage - step);
      }
    }
    renderPage(transition);
    return transition;
  }
  if (r.pages[r.item]?.kind === "text") {
    const next = r.textPage + delta;
    if (next >= 0 && next < r.textTotal) {
      const transition = beginPageTransition(delta, interactive);
      if (interactive && !transition) return;
      r.textPage = next;
      $("#textflow").style.transform = `translateX(${-next * r.textStep}px)`;
      syncTextAnchor();
      finishPageTransition(transition);
      updateCounter();
      scheduleSave();
      return transition;
    }
  }
  const next = delta > 0
    ? r.item + (r.pages[r.item]?.kind === "image" ? r.imageCount || 1 : 1)
    : previousSpreadIndex(r, r.item, r.pages.length, r.imageWide, isDouble(), (i) => r.pages[i]?.kind === "image");
  if ((delta < 0 && r.item === 0) || next < 0 || next >= r.pages.length) {
    if (delta > 0 && !interactive) changeChapter(1);
    else toast("첫 페이지입니다");
    return;
  }
  const transition = beginPageTransition(delta, interactive);
  if (interactive && !transition) return;
  r.item = next;
  r.offset = delta < 0 && r.pages[next].kind === "text" ? 0.999 : 0;
  renderPage(transition);
  return transition;
}
function fraction() {
  if (!reader) return 0;
  if (isScroll()) {
    if (reader.scrollAtBottom) return 1;
    if (reader.pdf) {
      return Math.min(0.999, Math.max(0, (reader.pdfPage - 0.5) / Math.max(1, reader.pdf.numPages)));
    }
    if (reader.pages.length === 1 && reader.pages[0]?.kind === "text") {
      return typeof reader.scrollFrac === "number" ? reader.scrollFrac : reader.offset;
    }
    return Math.min(0.999, Math.max(0, (reader.item + 0.5) / Math.max(1, reader.pages.length)));
  }
  if (reader.pdf)
    return (
      Math.min(reader.pdf.numPages, reader.pdfPage + ((reader.pdfCount || (isDouble() ? 2 : 1)) - 1)) /
      reader.pdf.numPages
    );
  return Math.min(
    1,
    (reader.item +
      (reader.pages[reader.item]?.kind === "text"
        ? (reader.textPage + 1) / Math.max(1, reader.textTotal)
        : reader.imageCount || 1)) /
      Math.max(1, reader.pages.length),
  );
}
function updateCounter() {
  const r = reader;
  const scrollMode = isScroll();
  if (scrollMode) {
    const singleText = !r.pdf && r.pages.length === 1 && r.pages[0]?.kind === "text";
    $("#counter").textContent = r.pdf
      ? `${r.pdfPage} / ${r.pdf.numPages}쪽`
      : singleText
        ? `${Math.round(fraction() * 100)}%`
        : `${r.item + 1} / ${r.pages.length}쪽`;
  } else {
    $("#counter").textContent = r.pdf
      ? `${r.pdfPage}${r.pdfCount === 2 ? "–" + (r.pdfPage + 1) : ""} / ${r.pdf.numPages}쪽`
      : r.pages[r.item]?.kind === "text"
        ? `${r.item + 1}/${r.pages.length} · ${r.textPage + 1}/${r.textTotal}쪽`
        : `${r.item + 1}${r.imageCount === 2 ? "–" + (r.item + 2) : ""} / ${r.pages.length}쪽`;
  }
  $("#seek").value = Math.round(fraction() * 1000);
  const spreadBtn = $("#spread");
  if (spreadBtn) spreadBtn.hidden = scrollMode;
  const shiftBtn = $("#shiftSpread");
  if (shiftBtn) shiftBtn.hidden = scrollMode || !isDouble() || (!r.pdf && r.pages[r.item]?.kind === "text");
  const scrollToggleBtn = $("#scrollModeToggle");
  if (scrollToggleBtn) scrollToggleBtn.hidden = !scrollMode;
}
function scheduleSave() {
  if (pageTransition?.interactive && !pageTransition.committed) return;
  clearTimeout(saveTimer);
  saveTimer = setTimeout(persist, 500);
}
function readerPosition(r) {
  const pos = { item: r.item, offset: r.offset, pdfPage: r.pdfPage };
  if (r.soloPages?.size) pos.soloPages = [...r.soloPages].sort((a, b) => a - b);
  return pos;
}
async function persist() {
  if (!reader || (pageTransition?.interactive && !pageTransition.committed)) return;
  clearTimeout(saveTimer);
  const r = reader;
  try {
    await api(`/books/${r.id}/progress`, "PUT", {
      position: readerPosition(r),
      fraction: fraction(),
      finished: fraction() >= 1,
    });
  } catch (e) {
    toast("진행도 저장 실패: " + e.message);
  }
}
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "hidden") persist();
});
window.addEventListener("pagehide", () => {
  if (reader)
    fetch(`/api/books/${reader.id}/progress`, {
      method: "PUT",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        position: readerPosition(reader),
        fraction: fraction(),
        finished: fraction() >= 1,
      }),
      keepalive: true,
    });
});
window.addEventListener("resize", () => {
  cancelPageTransition();
  if (!reader) return;
  syncTextAnchor();
  if (isScroll()) {
    const vp = $("#scrollViewport");
    if (vp && reader._lastScrollWidth && Math.abs(vp.clientWidth - reader._lastScrollWidth) < 2) {
      return;
    }
  }
  clearTimeout(resizeTimer);
  resizeTimer = setTimeout(() => {
    if (reader) renderPage();
  }, 180);
});
document.addEventListener("keydown", (e) => {
  if (reader && e.key === "Tab") showReaderChrome(true);
  if (
    reader &&
    e.code === "Space" &&
    !/INPUT|SELECT|TEXTAREA|BUTTON/.test(e.target.tagName)
  ) {
    e.preventDefault();
    showReaderChrome(!$(".reader").classList.contains("chrome-visible"));
    return;
  }
  if (!reader || /INPUT|SELECT|TEXTAREA/.test(e.target.tagName)) return;
  if (isScroll()) {
    const vp = $("#scrollViewport");
    if (vp && ["ArrowDown", "ArrowUp", "PageDown", "PageUp"].includes(e.key)) {
      e.preventDefault();
      const step = e.key === "PageDown" || e.key === "PageUp" ? vp.clientHeight * 0.85 : vp.clientHeight * 0.25;
      vp.scrollBy({
        top: e.key === "ArrowDown" || e.key === "PageDown" ? step : -step,
        behavior: "smooth",
      });
      return;
    }
    if (e.key === "Escape") $("#back")?.click();
    return;
  }
  if (e.key === "ArrowRight") {
    e.preventDefault();
    turn(activeSettings().direction === "rtl" ? -1 : 1);
  }
  if (e.key === "ArrowLeft") {
    e.preventDefault();
    turn(activeSettings().direction === "rtl" ? 1 : -1);
  }
  if (e.key === "Escape") $("#back")?.click();
});
let readerPanelListeners;
function closeReaderSettings() {
  readerPanelListeners?.abort();
  readerPanelListeners = null;
  const panel = $(".reader-panel");
  if (!panel) return;
  panel.remove();
  showReaderChrome(true);
}
function readerSettings() {
  if ($(".reader-panel")) return closeReaderSettings();
  showReaderChrome(true);
  const panel = document.createElement("section");
  panel.className = "reader-panel card";
  const scope = bookSettingKey(reader);
  const effective = activeSettings();
  panel.innerHTML = `<div class="reader-panel-head"><h3>읽기 설정</h3><button id="closePanel" aria-label="설정 닫기">×</button></div><div class="scope-banner"><div><strong>${reader.folder?.length ? `이 폴더 전용 설정 · ${escape(reader.folder.at(-1))}` : `이 책 전용 설정 · ${escape(reader.title)}`}</strong><br><small>이 폴더의 책에만 적용 · 테마는 전역</small></div><button id="resetBookSettings" ${settings.folderSettings?.[scope] ? "" : "disabled"}>전역 기본값으로 되돌리기</button></div><div class="setting-block"><span class="setting-block-label">테마</span>${segMarkup("rtheme", [["light", "라이트"], ["dark", "다크"]], settings.theme)}</div><div class="setting-block"><span class="setting-block-label">읽는 방향</span>${segMarkup("rdirection", [["ltr", "왼쪽 → 오른쪽"], ["rtl", "오른쪽 → 왼쪽"]], effective.direction)}</div><div class="setting-block"><span class="setting-block-label">화면 이동 방식</span>${segMarkup("rtransition", [["none", "없음"], ["slide", "슬라이드"], ["curl", "책장 넘김"], ["scroll", "세로 스크롤"]], effective.transition)}</div><div class="setting-block"><span class="setting-block-label">네비바 표시</span>${segMarkup("ralwaysShowChrome", [["false", "터치 시 표시"], ["true", "상시 표시"]], String(effective.alwaysShowChrome === true))}</div><div class="setting-block"><span class="setting-block-label">페이지 보기 · 화면 전체에 맞춤</span>${segMarkup("rspread", [["single", "한쪽 보기"], ["double", "두쪽 보기"], ["auto", "자동 배치"]], effective.spread)}</div><div class="setting-block"><span class="setting-block-label">첫 페이지 보기</span>${segMarkup("rcoverSingle", [["false", "두 쪽부터 시작"], ["true", "첫 페이지 1쪽만 (표지)"]], String(effective.coverSingle === true))}</div><div class="setting-block"><label class="setting-block-label" for="rfont">글자 크기 <span class="status-pill info" id="fontValue">${effective.font}px</span></label><input id="rfont" type="range" min="14" max="32" value="${effective.font}"></div><div class="setting-block"><span class="setting-block-label">줄 간격</span>${segMarkup("rline", [["1.5", "좁게"], ["1.9", "보통"], ["2.3", "넓게"]], String(effective.line))}</div><div class="row"><button id="fullscreen">전체 화면</button>${me.admin && reader.pages[reader.item]?.kind === "image" ? '<button id="setCover">현재 페이지를 표지로</button>' : ""}</div><details style="margin-top:16px"><summary>목차 · 파일 순서 (${reader.pages.length})</summary>${reader.pages.map((p, i) => `<button class="chapter" data-chapter="${i}">${i + 1}. ${escape(p.name)}</button>`).join("")}</details>`;
  $(".reader").append(panel);
  readerPanelListeners = new AbortController();
  const outsidePanel = (e) => {
    if (panel.contains(e.target) || e.target.closest?.("#readerSettings")) return;
    // Keep the dismissal gesture out of canvas navigation and toolbar actions.
    e.preventDefault();
    e.stopImmediatePropagation();
    if (e.type === "click") closeReaderSettings();
  };
  // Consume pointerdown before the canvas can start a swipe. The following
  // click closes the panel and is consumed before it can turn a page.
  for (const event of ["pointerdown", "pointerup", "click"])
    document.addEventListener(event, outsidePanel, {
      capture: true,
      passive: false,
      signal: readerPanelListeners.signal,
    });
  $("#closePanel").onclick = closeReaderSettings;
  $("#resetBookSettings").onclick = () => {
    syncTextAnchor();
    clearBookOverride();
    saveSettings();
    $("#resetBookSettings").disabled = true;
    const reset = activeSettings();
    $("#rdirection")._syncSeg?.(reset.direction);
    $("#rtransition")._syncSeg?.(reset.transition);
    $("#ralwaysShowChrome")._syncSeg?.(String(reset.alwaysShowChrome === true));
    $("#rspread")._syncSeg?.(reset.spread);
    $("#rcoverSingle")._syncSeg?.(String(reset.coverSingle === true));
    $("#rfont").value = reset.font;
    $("#fontValue").textContent = reset.font + "px";
    $("#rline")._syncSeg?.(String(reset.line));
    $(".reader").dataset.direction = reset.direction;
    $("#spread").textContent = spreadLabel();
    showReaderChrome(true);
    renderPage();
  };
  for (const key of ["theme", "direction", "spread", "coverSingle", "alwaysShowChrome", "line", "transition"]) {
    const initialVal = key === "theme"
      ? settings.theme
      : (key === "coverSingle" || key === "alwaysShowChrome")
        ? String(activeSettings()[key] === true)
        : String(activeSettings()[key]);
    bindSegControl($("#r" + key), initialVal, (val) => {
      syncTextAnchor();
      if (key === "theme") settings.theme = val;
      else setBookSetting(key, (key === "coverSingle" || key === "alwaysShowChrome") ? val === "true" : key === "line" ? Number(val) : val);
      if (key === "transition" && val !== "scroll") reader.lastPagedTransition = val;
      saveSettings();
      $("#resetBookSettings").disabled = !settings.folderSettings?.[scope];
      $(".reader").dataset.direction = activeSettings().direction;
      if (key === "spread") $("#spread").textContent = spreadLabel();
      if (key === "alwaysShowChrome") showReaderChrome(true);
      renderPage();
    });
  }
  $("#rfont").oninput = (e) => {
    syncTextAnchor();
    setBookSetting("font", Number(e.target.value));
    $("#fontValue").textContent = activeSettings().font + "px";
    $("#resetBookSettings").disabled = !settings.folderSettings?.[scope];
    renderPage();
  };
  $("#rfont").onchange = saveSettings;
  $("#fullscreen").onclick = () => {
    if (document.fullscreenElement) document.exitFullscreen();
    else
      $(".reader")
        .requestFullscreen?.()
        .catch(() => toast("이 브라우저에서는 전체 화면을 사용할 수 없습니다"));
  };
  if ($("#setCover"))
    $("#setCover").onclick = async () => {
      try {
        await api(`/books/${reader.id}/cover`, "PUT", { page: reader.item });
        toast("표지를 변경했습니다");
      } catch (e) {
        toast(e.message);
      }
    };
  panel.querySelectorAll("[data-chapter]").forEach(
    (b) =>
      (b.onclick = () => {
        reader.item = Number(b.dataset.chapter);
        reader.offset = 0;
        reader.scrollAtBottom = false;
        closeReaderSettings();
        renderPage();
      }),
  );
}
boot();
