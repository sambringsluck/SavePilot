import { invoke } from "@tauri-apps/api/core";
import { open } from "@tauri-apps/plugin-dialog";
import { watch, type UnwatchFn } from "@tauri-apps/plugin-fs";
import { isEnabled, enable, disable } from "@tauri-apps/plugin-autostart";
import { openUrl } from "@tauri-apps/plugin-opener";
import { load } from "@tauri-apps/plugin-store";
import { ReviewQueue } from "./reviewQueue";
import { editedAction, effectiveFileName, parentFolder, reviewAction, reviewBadge } from "./review";
import appIcon from "../src-tauri/icons/128x128.png";
import "./styles.css";

type Suggestion = {
  source: string;
  revision: string;
  destination: string;
  proposed_file_name: string;
  reason: string;
  confidence: number;
  creates_folder: boolean;
  changes_name: boolean;
  actionable: boolean;
  summary: string;
  signals: string[];
};

type Settings = {
  watched: string[];
  roots: string[];
  launchAtLogin: boolean;
  completedWelcome: boolean;
};

type Doctor = {
  version: string;
  pdf: boolean;
  ocr: boolean;
  ollama: { available: boolean; models: string[] };
};

type UpdateInfo = {
  current_version: string;
  version: string;
  title: string;
  notes: string;
  download_url: string;
  release_url: string;
};

const defaultSettings: Settings = {
  watched: [],
  roots: [],
  launchAtLogin: false,
  completedWelcome: false,
};

const inTauri = "__TAURI_INTERNALS__" in window;
const browserMemory = new Map<string, unknown>();
const store = inTauri ? await load("settings.json", { autoSave: 150 }) : {
  async get<T>(key: string): Promise<T | undefined> { return browserMemory.get(key) as T | undefined; },
  async set(key: string, value: unknown): Promise<void> { browserMemory.set(key, value); },
  async save(): Promise<void> {},
};
let settings = { ...defaultSettings, ...await store.get<Settings>("settings") };
const queue = new ReviewQueue<Suggestion>();
let deciding = false;
let selectedSource = "";
let unwatchers: UnwatchFn[] = [];
let doctor: Doctor | null = null;
let availableUpdate: UpdateInfo | null = null;
let checkingUpdate = false;
let scanning = false;
let folderPathSuggestions: string[] = [];
let pathSearchTimer: number | undefined;
let pathSearchSequence = 0;
const pendingPaths = new Map<string, {ticket: number; timer: number}>();

const app = document.querySelector<HTMLDivElement>("#app")!;

function escapeHtml(value: string): string {
  return value.replace(/[&<>'"]/g, character => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", "'": "&#39;", '"': "&quot;",
  })[character]!);
}

function basename(path: string): string {
  return path.split(/[\\/]/).filter(Boolean).at(-1) ?? path;
}

async function saveSettings(): Promise<void> {
  await store.set("settings", settings);
  await store.save();
}

async function warmFolderPathIndex(): Promise<void> {
  if (!inTauri) return;
  const roots = [...new Set([...settings.roots, ...settings.watched])];
  await invoke<number>("warm_folder_index", { roots }).catch(() => 0);
}

async function chooseFolder(target: "watch" | "root"): Promise<void> {
  const selected = inTauri
    ? await open({ directory: true, multiple: false, title: target === "watch" ? "选择监听文件夹" : "选择归档根目录" })
    : window.prompt(target === "watch" ? "输入监听文件夹（浏览器预览）" : "输入归档根目录（浏览器预览）");
  if (typeof selected !== "string") return;
  const list = target === "watch" ? settings.watched : settings.roots;
  if (!list.includes(selected)) list.push(selected);
  await saveSettings();
  render();
  void warmFolderPathIndex();
}

async function completeWelcome(): Promise<void> {
  if (!settings.watched.length || !settings.roots.length) return;
  settings.completedWelcome = true;
  await saveSettings();
  await startWatchers();
  render();
  void warmFolderPathIndex();
  await scanExisting();
}

async function analyzePath(path: string, ticket: number): Promise<void> {
  try {
    if (!settings.roots.length) return;
    const suggestion = await invoke<Suggestion | null>("analyze_file", { path, roots: settings.roots });
    queue.publish(path, suggestion, ticket);
    refreshQueueView();
  } catch {
    // A watcher event can outlive a disconnected directory or a download.
  } finally {
    queue.end(ticket);
  }
}

function scheduleAnalyze(path: string): void {
  const prior = pendingPaths.get(path);
  const ticket = queue.begin(path);
  if (prior) {
    window.clearTimeout(prior.timer);
    queue.end(prior.ticket);
  }
  const timer = window.setTimeout(() => {
    pendingPaths.delete(path);
    void analyzePath(path, ticket);
  }, 1200);
  pendingPaths.set(path, { ticket, timer });
}

async function startWatchers(): Promise<void> {
  for (const stop of unwatchers) stop();
  unwatchers = [];
  for (const folder of settings.watched) {
    try {
      const stop = await watch(folder, event => {
        if (typeof event.type === "object" && "access" in event.type) return;
        for (const path of event.paths) scheduleAnalyze(path);
      }, { recursive: false, delayMs: 700 });
      unwatchers.push(stop);
    } catch {
      // The folder can be disconnected; settings keeps it so the user can repair it.
    }
  }
  const status = document.querySelector<HTMLElement>("#watch-status");
  if (status) {
    status.dataset.active = String(unwatchers.length > 0);
    status.textContent = unwatchers.length ? "后台监听中" : "监听未连接";
  }
}

async function scanExisting(): Promise<void> {
  if (scanning || !settings.watched.length || !settings.roots.length) return;
  const ticket = queue.begin();
  scanning = true;
  refreshQueueView();
  try {
    const results = await invoke<Suggestion[]>("scan_existing", {
      watched: settings.watched, roots: settings.roots, limit: 120,
    });
    queue.scan(results, ticket);
  } finally {
    queue.end(ticket);
    scanning = false;
    refreshQueueView();
  }
}

async function rebuildIndex(): Promise<void> {
  scanning = true;
  render();
  try {
    const result = await invoke<{ folders: number }>("rebuild_index", { roots: settings.roots });
    await warmFolderPathIndex();
    alert(`已更新 ${result.folders} 个文件夹主题`);
  } finally {
    scanning = false;
    render();
  }
}

async function decideSelected(keep: boolean): Promise<void> {
  const suggestion = queue.items.find(item => item.source === selectedSource);
  if (!suggestion || deciding) return;
  const destination = (document.querySelector<HTMLInputElement>("#destination")?.value ?? "").trim();
  const name = (document.querySelector<HTMLInputElement>("#filename")?.value ?? "").trim();
  const expectedAction = document.querySelector<HTMLButtonElement>("#confirm")?.dataset.action;
  if (!keep && (!destination || !name || !expectedAction)) return;
  const ticket = queue.begin(suggestion.source);
  deciding = true;
  try {
    const base = { source: suggestion.source, revision: suggestion.revision };
    const result = await invoke<{ destination: string; revision: string | null }>(
      keep ? "keep_suggestion" : "confirm_suggestion", keep ? base : { ...base, destination, name, expectedAction });
    queue.handled(suggestion.source, suggestion.revision);
    if (result.revision) queue.handled(result.destination, result.revision);
    // If a concurrent edit arrived around the decision, let that new version through.
    scheduleAnalyze(suggestion.source);
    if (result.destination !== suggestion.source && settings.watched.includes(parentFolder(result.destination))) {
      scheduleAnalyze(result.destination);
    }
  } catch (error) {
    alert(String(error));
    scheduleAnalyze(suggestion.source);
  } finally {
    deciding = false;
    queue.end(ticket);
    refreshQueueView();
  }
}

async function refreshDoctor(): Promise<void> {
  try {
    doctor = await invoke<Doctor>("engine_doctor");
  } catch {
    doctor = null;
  }
  const status = document.querySelectorAll(".enhancement span");
  if (status.length === 2) {
    status[0].textContent = doctor?.ollama.available
      ? `Ollama 已连接${doctor.ollama.models.length ? ` · ${doctor.ollama.models.length} 个模型` : ""}` : "Ollama 未连接（可选）";
    status[1].textContent = `PDF ${doctor?.pdf ? "可用" : "基础模式"} · OCR ${doctor?.ocr ? "可用" : "未安装"}`;
  }
}

async function checkForUpdate(manual = false): Promise<void> {
  if (checkingUpdate || !inTauri) return;
  checkingUpdate = true;
  let succeeded = false;
  try {
    availableUpdate = await invoke<UpdateInfo | null>("check_for_update");
    succeeded = true;
  } catch {
    if (manual) alert("暂时无法检查更新，请稍后重试");
  } finally {
    checkingUpdate = false;
    const badge = document.querySelector<HTMLButtonElement>("#show-update");
    if (badge) {
      badge.hidden = !availableUpdate;
      badge.title = availableUpdate ? `下载 ${availableUpdate.version}` : "";
    }
    const dialog = document.querySelector<HTMLDialogElement>("#update-dialog");
    if (dialog && availableUpdate) {
      dialog.querySelector("h2")!.textContent = `发现新版本 ${availableUpdate.version}`;
      dialog.querySelector(".update-title")!.textContent = availableUpdate.title;
      dialog.querySelector(".update-notes")!.textContent = availableUpdate.notes || "包含最新的功能改进和问题修复。";
    }
    if (manual && succeeded) {
      if (availableUpdate) (document.querySelector("#update-dialog") as HTMLDialogElement)?.showModal();
      else alert("当前已经是最新版本");
    }
  }
}

async function downloadUpdate(): Promise<void> {
  if (!availableUpdate) return;
  await openUrl(availableUpdate.download_url);
}

async function toggleAutostart(checked: boolean): Promise<void> {
  checked ? await enable() : await disable();
  settings.launchAtLogin = await isEnabled();
  await saveSettings();
  render();
}

function welcomeView(): string {
  const watched = settings.watched.map(path => `<span class="path-chip">${escapeHtml(path)}<button data-remove-watch="${escapeHtml(path)}">×</button></span>`).join("");
  const roots = settings.roots.map(path => `<span class="path-chip">${escapeHtml(path)}<button data-remove-root="${escapeHtml(path)}">×</button></span>`).join("");
  return `<main class="welcome">
    <img class="brand-icon" src="${appIcon}" alt="">
    <h1>设置 SavePilot</h1>
    <p class="lead">选择监听位置和归档范围。每次移动或改名，都由你确认。</p>
    <section class="setup-card">
      <div><strong>监听位置</strong><p>新文件出现的位置，例如“下载”或“桌面”。</p><div class="chips">${watched || "<em>尚未选择</em>"}</div></div>
      <button class="secondary" id="add-watch">选择文件夹</button>
      <div><strong>归档范围</strong><p>SavePilot 从这些目录学习你的分类结构。</p><div class="chips">${roots || "<em>尚未选择</em>"}</div></div>
      <button class="secondary" id="add-root">选择文件夹</button>
    </section>
    <button class="primary large" id="start" ${!settings.watched.length || !settings.roots.length ? "disabled" : ""}>开始使用</button>
  </main>`;
}

function fileIcon(path: string): string {
  const suffix = basename(path).match(/\.([a-z0-9]{1,6})$/i)?.[1].toUpperCase() ?? "";
  const type = suffix === "PDF" ? "pdf" : /^(XLSX?|CSV|ODS)$/.test(suffix) ? "sheet" : "document";
  return `<span aria-hidden="true" class="file-icon ${type}"><span>${suffix || "···"}</span></span>`;
}

function detailView(suggestion?: Suggestion): string {
  if (!suggestion) return `<section class="empty"><span class="empty-icon" aria-hidden="true">✓</span><h2>审核队列已清空</h2><p>新建议会出现在这里。</p><button class="secondary" id="scan-empty">扫描现有文件</button></section>`;
  const name = basename(suggestion.source);
  const action = editedAction(suggestion.source, suggestion.destination, suggestion.proposed_file_name);
  const confidence = reviewAction(suggestion) === "move" ? reviewBadge(suggestion) : "";
  return `<section class="detail" data-source-path="${escapeHtml(suggestion.source)}" data-revision="${escapeHtml(suggestion.revision)}">
    <header class="file-header">${fileIcon(suggestion.source)}<div><h1>${escapeHtml(name)}</h1><p class="source-location"><span>当前位置</span><bdi dir="auto">${escapeHtml(parentFolder(suggestion.source))}</bdi></p></div></header>
    <section class="decision" aria-labelledby="action-title">
      <header class="decision-header"><h2 id="action-title">${escapeHtml(action.title)}</h2><span id="new-folder" ${suggestion.creates_folder ? "" : "hidden"}>将新建文件夹</span></header>
      <div class="fields">
        <label for="destination">目标文件夹</label><div class="path-autocomplete"><input id="destination" value="${escapeHtml(suggestion.destination)}" title="${escapeHtml(suggestion.destination)}" dir="auto" spellcheck="false" autocomplete="off"><div class="path-suggestions" id="path-suggestions"></div></div>
        <label for="filename">保存文件名 <span class="filename-policy">同名时自动加序号</span></label><input id="filename" value="${escapeHtml(suggestion.proposed_file_name)}" dir="auto" spellcheck="false" autocomplete="off" aria-describedby="effective-name"><small id="effective-name" hidden></small>
      </div>
      <footer class="actions"><button class="secondary" id="dismiss" ${action.keep ? "" : "hidden"}>${action.keep}</button><button class="primary" id="confirm" data-action="${action.kind}">${action.confirm}</button></footer>
    </section>
    <details class="evidence"><summary>判断依据<span id="review-badge" ${confidence ? "" : "hidden"}>${confidence}</span></summary>
      <div class="evidence-content">
        ${suggestion.reason ? `<p>${escapeHtml(suggestion.reason)}</p>` : ""}
        ${suggestion.summary ? `<h3>内容摘要</h3><p>${escapeHtml(suggestion.summary)}</p>` : ""}
        ${suggestion.signals.length ? `<p class="signals">识别线索　${suggestion.signals.map(escapeHtml).join(" · ")}</p>` : ""}
      </div>
    </details>
  </section>`;
}

function syncDraft(): void {
  const item = queue.items.find(row => row.source === selectedSource);
  const destination = document.querySelector<HTMLInputElement>("#destination")?.value.trim();
  const name = document.querySelector<HTMLInputElement>("#filename")?.value.trim();
  const confirm = document.querySelector<HTMLButtonElement>("#confirm");
  if (!item || !confirm) return;
  const ready = Boolean(destination && name);
  const effective = name ? effectiveFileName(item.source, name) : "";
  const hint = document.querySelector<HTMLElement>("#effective-name")!;
  hint.hidden = !effective || effective === name;
  hint.textContent = hint.hidden ? "" : `实际保存文件名：${effective}`;
  const action = editedAction(item.source, destination ?? "", name ?? "");
  confirm.disabled = !ready;
  confirm.dataset.action = action.kind;
  confirm.textContent = ready ? action.confirm : "确认";
  document.querySelector("#action-title")!.textContent = ready ? action.title : "编辑存放位置和文件名";
  const dismiss = document.querySelector<HTMLButtonElement>("#dismiss")!;
  dismiss.hidden = ready && !action.keep;
  dismiss.textContent = ready ? action.keep : "保留原文件";
  document.querySelector<HTMLElement>("#review-badge")!.hidden = destination !== item.destination || reviewAction(item) !== "move";
  document.querySelector<HTMLElement>("#new-folder")!.hidden = destination !== item.destination || !item.creates_folder;
}

function renderPathSuggestions(input?: HTMLInputElement): void {
  const container = document.querySelector<HTMLDivElement>("#path-suggestions");
  if (!container) return;
  container.innerHTML = folderPathSuggestions
    .filter(path => path !== input?.value)
    .map(path => `<button type="button" data-path-suggestion="${escapeHtml(path)}"><span>▱</span><strong>${escapeHtml(path)}</strong></button>`)
    .join("");
  container.querySelectorAll<HTMLButtonElement>("[data-path-suggestion]").forEach(button => {
    button.addEventListener("mousedown", event => event.preventDefault());
    button.addEventListener("click", () => {
      const destination = document.querySelector<HTMLInputElement>("#destination");
      if (destination) {
        destination.value = button.dataset.pathSuggestion ?? destination.value;
        destination.title = destination.value;
        syncDraft();
        destination.focus();
      }
      folderPathSuggestions = [];
      renderPathSuggestions(destination ?? undefined);
    });
  });
}

function bindPathAutocomplete(): void {
  const input = document.querySelector<HTMLInputElement>("#destination");
  if (!input) return;
  input.addEventListener("input", () => {
    input.title = input.value;
    syncDraft();
    if (pathSearchTimer !== undefined) window.clearTimeout(pathSearchTimer);
    const searchSequence = ++pathSearchSequence;
    const query = input.value.trim();
    if (query.length < 2) {
      folderPathSuggestions = [];
      renderPathSuggestions(input);
      return;
    }
    pathSearchTimer = window.setTimeout(async () => {
      const roots = [...new Set([...settings.roots, ...settings.watched])];
      const results = inTauri
        ? await invoke<string[]>("search_folders", { query, roots, limit: 8 }).catch(() => [])
        : [];
      if (searchSequence === pathSearchSequence
          && document.querySelector<HTMLInputElement>("#destination")?.value.trim() === query) {
        folderPathSuggestions = results;
        renderPathSuggestions(input);
      }
    }, 260);
  });
  input.addEventListener("focus", () => renderPathSuggestions(input));
  input.parentElement?.addEventListener("keydown", event => {
    if (event.key === "Escape") {
      ++pathSearchSequence;
      folderPathSuggestions = [];
      input.focus();
      renderPathSuggestions(input);
      return;
    }
    const buttons = Array.from(document.querySelectorAll<HTMLButtonElement>("#path-suggestions button"));
    if (!buttons.length || (event.key !== "ArrowDown" && event.key !== "ArrowUp")) return;
    event.preventDefault();
    const at = buttons.indexOf(document.activeElement as HTMLButtonElement);
    const next = event.key === "ArrowDown" ? Math.min(at + 1, buttons.length - 1) : at - 1;
    (buttons[next] ?? input).focus();
  });
  input.parentElement?.addEventListener("focusout", () => window.setTimeout(() => {
    if (input.parentElement?.contains(document.activeElement)) return;
    folderPathSuggestions = [];
    renderPathSuggestions(input);
  }, 120));
}

function queueMarkup(): string {
  return queue.items.map(item => {
    const active = item.source === selectedSource;
    const hint = reviewAction(item) === "rename" ? `改名为 ${item.proposed_file_name}` : `移至 ${basename(item.destination)}`;
    return `<button class="queue-item ${active ? "selected" : ""}" ${active ? 'aria-current="true"' : ""} title="${escapeHtml(item.source)}" data-source="${escapeHtml(item.source)}">${fileIcon(item.source)}<span class="queue-copy"><strong>${escapeHtml(basename(item.source))}</strong><small>${escapeHtml(hint)}</small></span></button>`;
  }).join("");
}

function refreshQueueView(): void {
  const sidebar = app.querySelector(".queue");
  if (!sidebar) return;
  const selected = queue.items.find(item => item.source === selectedSource) ?? queue.items[0];
  selectedSource = selected?.source ?? "";
  const focusedRow = sidebar.contains(document.activeElement)
    ? (document.activeElement as HTMLElement).closest<HTMLElement>("[data-source]")?.dataset.source : undefined;
  sidebar.innerHTML = queueMarkup();
  if (focusedRow) sidebar.querySelector<HTMLButtonElement>(`[data-source="${CSS.escape(focusedRow)}"]`)?.focus({ preventScroll: true });
  const count = app.querySelector(".queue-heading b");
  if (count) count.textContent = String(queue.items.length);
  const scan = app.querySelector("#scan");
  if (scan) {
    scan.querySelector(".scan-label")!.textContent = scanning ? "扫描中…" : "扫描现有文件";
    (scan as HTMLButtonElement).disabled = scanning;
  }
  const detail = app.querySelector<HTMLElement>(".detail, .empty");
  if (detail && (detail.dataset.sourcePath !== selected?.source || detail.dataset.revision !== selected?.revision)) {
    detail.outerHTML = detailView(selected);
    bindDetail();
  }
}

function appView(): string {
  const selected = queue.items.find(item => item.source === selectedSource) ?? queue.items[0];
  if (selected && selectedSource !== selected.source) selectedSource = selected.source;
  return `<div class="shell">
    <aside aria-label="审核队列"><div class="sidebar-brand"><img src="${appIcon}" alt=""><strong>SavePilot</strong></div>
      <div class="queue-heading"><span>待审核文件</span><b>${queue.items.length}</b></div>
      <div class="queue">${queueMarkup()}</div>
      <div class="sidebar-bottom"><button class="nav" id="scan" ${scanning ? "disabled" : ""}><span class="nav-icon" aria-hidden="true">↻</span><span class="scan-label">${scanning ? "扫描中…" : "扫描现有文件"}</span></button><button class="nav" id="settings"><span class="nav-icon" aria-hidden="true">⚙</span>设置</button></div>
    </aside>
    <main class="workspace"><div class="topbar"><strong>文件审核</strong><span id="watch-status" data-active="${unwatchers.length > 0}">${unwatchers.length ? "后台监听中" : "监听未连接"}</span><button class="update-badge" id="show-update" ${availableUpdate ? `title="下载 ${escapeHtml(availableUpdate.version)}"` : "hidden"}>新版本</button></div>${detailView(selected)}</main>
    <dialog id="settings-dialog"><form method="dialog"><header><h2>设置</h2><button value="close" aria-label="关闭">×</button></header>
      <label>监听文件夹</label><div class="settings-list">${settings.watched.map(path => `<span>${escapeHtml(path)}<button type="button" data-remove-watch="${escapeHtml(path)}">移除</button></span>`).join("")}</div><button type="button" class="secondary" id="settings-add-watch">添加…</button>
      <label>归档根目录</label><div class="settings-list">${settings.roots.map(path => `<span>${escapeHtml(path)}<button type="button" data-remove-root="${escapeHtml(path)}">移除</button></span>`).join("")}</div><button type="button" class="secondary" id="settings-add-root">添加…</button>
      <label class="toggle"><input type="checkbox" id="autostart" ${settings.launchAtLogin ? "checked" : ""}> 登录系统时启动</label>
      <div class="enhancement"><strong>高级识别</strong><button type="button" class="text-button" id="refresh-doctor">重新检查</button><span>${doctor?.ollama.available ? `Ollama 已连接${doctor.ollama.models.length ? ` · ${doctor.ollama.models.length} 个模型` : ""}` : "Ollama 未连接（可选）"}</span><span>PDF ${doctor?.pdf ? "可用" : "基础模式"} · OCR ${doctor?.ocr ? "可用" : "未安装"}</span></div>
      <div class="dialog-actions"><div><button type="button" class="secondary" id="reindex">更新文件夹主题</button><button type="button" class="ghost compact" id="check-update">${checkingUpdate ? "检查中…" : "检查更新"}</button></div><button class="primary" value="close">完成</button></div>
    </form></dialog>
    <dialog id="update-dialog"><form method="dialog"><header><div><h2>发现新版本 ${availableUpdate ? escapeHtml(availableUpdate.version) : ""}</h2></div><button value="close" aria-label="关闭">×</button></header>
      <p class="update-title">${availableUpdate ? escapeHtml(availableUpdate.title) : ""}</p><div class="update-notes">${availableUpdate ? escapeHtml(availableUpdate.notes || "包含最新的功能改进和问题修复。") : ""}</div>
      <div class="dialog-actions"><button type="button" class="ghost" id="release-page">查看发布页</button><button type="button" class="primary" id="download-update">下载更新</button></div>
    </form></dialog>
  </div>`;
}

function bindCommon(): void {
  document.querySelectorAll<HTMLElement>("[data-remove-watch]").forEach(button => button.addEventListener("click", async () => {
    settings.watched = settings.watched.filter(path => path !== button.dataset.removeWatch);
    await saveSettings(); await startWatchers(); render();
    void warmFolderPathIndex();
  }));
  document.querySelectorAll<HTMLElement>("[data-remove-root]").forEach(button => button.addEventListener("click", async () => {
    settings.roots = settings.roots.filter(path => path !== button.dataset.removeRoot);
    await saveSettings(); render();
    void warmFolderPathIndex();
  }));
}

function bindDetail(): void {
  ++pathSearchSequence;
  folderPathSuggestions = [];
  document.querySelector("#scan-empty")?.addEventListener("click", () => void scanExisting());
  document.querySelector("#confirm")?.addEventListener("click", () => void decideSelected(false));
  document.querySelector("#dismiss")?.addEventListener("click", () => void decideSelected(true));
  document.querySelector("#filename")?.addEventListener("input", syncDraft);
  bindPathAutocomplete();
}

function render(): void {
  app.innerHTML = settings.completedWelcome ? appView() : welcomeView();
  bindCommon();
  document.querySelector("#add-watch")?.addEventListener("click", () => void chooseFolder("watch"));
  document.querySelector("#add-root")?.addEventListener("click", () => void chooseFolder("root"));
  document.querySelector("#start")?.addEventListener("click", () => void completeWelcome());
  document.querySelector(".queue")?.addEventListener("click", event => {
    const button = (event.target as Element).closest<HTMLElement>("[data-source]");
    if (button) { selectedSource = button.dataset.source ?? ""; refreshQueueView(); }
  });
  document.querySelector("#scan")?.addEventListener("click", () => void scanExisting());
  bindDetail();
  document.querySelector("#refresh-doctor")?.addEventListener("click", () => void refreshDoctor());
  document.querySelector("#show-update")?.addEventListener("click", () => (document.querySelector("#update-dialog") as HTMLDialogElement)?.showModal());
  document.querySelector("#check-update")?.addEventListener("click", () => void checkForUpdate(true));
  document.querySelector("#download-update")?.addEventListener("click", () => void downloadUpdate());
  document.querySelector("#release-page")?.addEventListener("click", () => {
    if (availableUpdate) void openUrl(availableUpdate.release_url);
  });
  document.querySelector("#settings")?.addEventListener("click", () => {
    (document.querySelector("#settings-dialog") as HTMLDialogElement)?.showModal();
    if (!doctor) void refreshDoctor();
  });
  document.querySelector("#settings-add-watch")?.addEventListener("click", () => void chooseFolder("watch"));
  document.querySelector("#settings-add-root")?.addEventListener("click", () => void chooseFolder("root"));
  document.querySelector("#reindex")?.addEventListener("click", () => void rebuildIndex());
  document.querySelector<HTMLInputElement>("#autostart")?.addEventListener("change", event => void toggleAutostart((event.target as HTMLInputElement).checked));
}

render();
if (inTauri) {
  if (!settings.completedWelcome) await invoke("show_first_setup");
  const enabled = await isEnabled().catch(() => undefined);
  if (enabled !== undefined) {
    settings.launchAtLogin = enabled;
    const toggle = document.querySelector<HTMLInputElement>("#autostart");
    if (toggle) toggle.checked = enabled;
    // Rewrite existing opted-in registrations once so they also carry --background.
    if (enabled && !await store.get<boolean>("backgroundLoginRegistered")) {
      try {
        await enable();
        await store.set("backgroundLoginRegistered", true);
        await store.save();
      } catch {
        // Keep the existing registration and retry its upgrade on the next launch.
      }
    }
  }
}
if (settings.completedWelcome) {
  await startWatchers();
  void warmFolderPathIndex();
  if (inTauri) void scanExisting().catch(() => {});
  void refreshDoctor();
}
if (inTauri) void checkForUpdate();
