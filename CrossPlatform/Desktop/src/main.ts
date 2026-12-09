import { invoke } from "@tauri-apps/api/core";
import { open } from "@tauri-apps/plugin-dialog";
import { watch, type UnwatchFn } from "@tauri-apps/plugin-fs";
import { isEnabled, enable, disable } from "@tauri-apps/plugin-autostart";
import { openUrl } from "@tauri-apps/plugin-opener";
import { load } from "@tauri-apps/plugin-store";
import { ReviewQueue } from "./reviewQueue";
import { reviewAction, reviewBadge } from "./review";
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

function dirname(path: string): string {
  const pieces = path.split(/[\\/]/);
  pieces.pop();
  return pieces.join(path.includes("\\") ? "\\" : "/") || path;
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
  if (!keep && (!destination || !name)) return;
  const ticket = queue.begin(suggestion.source);
  deciding = true;
  try {
    const base = { source: suggestion.source, revision: suggestion.revision };
    const result = await invoke<{ destination: string; revision: string | null }>(
      keep ? "keep_suggestion" : "confirm_suggestion", keep ? base : { ...base, destination, name });
    queue.handled(suggestion.source, suggestion.revision);
    if (result.revision) queue.handled(result.destination, result.revision);
    // If a concurrent edit arrived around the decision, let that new version through.
    scheduleAnalyze(suggestion.source);
    if (result.destination !== suggestion.source && settings.watched.includes(dirname(result.destination))) {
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
    <div class="brand-mark" aria-hidden="true"><span></span></div>
    <p class="eyebrow">WELCOME TO SAVEPILOT</p>
    <h1>让每个文件，一开始就在正确的位置。</h1>
    <p class="lead">SavePilot 在本地理解文件内容，结合你的目录结构提出建议。移动和重命名永远由你确认。</p>
    <section class="setup-card">
      <div><strong>1　监听位置</strong><p>新文件出现的位置，例如“下载”或“桌面”。</p><div class="chips">${watched || "<em>尚未选择</em>"}</div></div>
      <button class="secondary" id="add-watch">选择文件夹</button>
      <div><strong>2　归档范围</strong><p>SavePilot 从这些目录学习你的分类结构。</p><div class="chips">${roots || "<em>尚未选择</em>"}</div></div>
      <button class="secondary" id="add-root">选择文件夹</button>
    </section>
    <button class="primary large" id="start" ${!settings.watched.length || !settings.roots.length ? "disabled" : ""}>开始使用</button>
    <p class="privacy">本地优先 · 不会擅自移动文件 · Ollama 可选</p>
  </main>`;
}

function detailView(suggestion?: Suggestion): string {
  if (!suggestion) return `<section class="empty"><div class="empty-icon">✓</div><h2>暂时没有待处理建议</h2><p>SavePilot 会继续在后台关注你选择的文件夹。</p><button class="secondary" id="scan-empty">扫描现有文件</button></section>`;
  return `<section class="detail" data-source-path="${escapeHtml(suggestion.source)}" data-revision="${escapeHtml(suggestion.revision)}">
    <header class="file-header"><div><p class="eyebrow">正在审核</p><h2 title="${escapeHtml(suggestion.source)}">${escapeHtml(basename(suggestion.source))}</h2><p title="${escapeHtml(dirname(suggestion.source))}">${escapeHtml(dirname(suggestion.source))}</p></div><span id="review-badge" class="confidence">${reviewBadge(suggestion)}</span></header>
    <div class="card destination-card"><label for="destination">推荐存放位置</label><div class="path-autocomplete"><input id="destination" value="${escapeHtml(suggestion.destination)}" spellcheck="false" autocomplete="off"><div class="path-suggestions" id="path-suggestions"></div></div><p>${suggestion.creates_folder ? "＋ 将新建文件夹　" : ""}${escapeHtml(suggestion.reason)}</p></div>
    <div class="card"><label for="filename">文件名</label><input id="filename" value="${escapeHtml(suggestion.proposed_file_name)}" spellcheck="false"><p>${suggestion.changes_name ? `建议从“${escapeHtml(basename(suggestion.source))}”重命名` : "文件名清晰，无需额外判断"}</p></div>
    <div class="card"><label>识别到的内容</label><p class="summary">${escapeHtml(suggestion.summary || "没有可显示的摘要")}</p><div class="signals">${suggestion.signals.map(signal => `<span>${escapeHtml(signal)}</span>`).join("")}</div></div>
    <footer class="actions"><button class="ghost" id="dismiss">${reviewAction(suggestion) === "rename" ? "保留原名" : "保留原位"}</button><button class="primary" id="confirm">确认</button></footer>
  </section>`;
}

function updateReviewBadge(destination: string): void {
  const selected = queue.items.find(item => item.source === selectedSource);
  const badge = document.querySelector<HTMLElement>("#review-badge");
  if (selected && badge) badge.hidden = destination.trim() !== selected.destination;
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
        updateReviewBadge(destination.value);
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
    updateReviewBadge(input.value);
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
  input.addEventListener("blur", () => window.setTimeout(() => {
    folderPathSuggestions = [];
    renderPathSuggestions(input);
  }, 120));
}

function queueMarkup(): string {
  return queue.items.map(item => `<button class="queue-item ${item.source === selectedSource ? "selected" : ""}" data-source="${escapeHtml(item.source)}"><strong>${escapeHtml(basename(item.source))}</strong><span>→ ${escapeHtml(reviewAction(item) === "rename" ? item.proposed_file_name : basename(item.destination))}</span></button>`).join("");
}

function refreshQueueView(): void {
  const sidebar = app.querySelector(".queue");
  if (!sidebar) return;
  const selected = queue.items.find(item => item.source === selectedSource) ?? queue.items[0];
  selectedSource = selected?.source ?? "";
  sidebar.innerHTML = queueMarkup();
  const count = app.querySelector(".nav.active b");
  if (count) count.textContent = String(queue.items.length);
  const scan = app.querySelector("#scan");
  if (scan) scan.textContent = `↻　${scanning ? "扫描中…" : "扫描现有文件"}`;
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
    <aside><div class="sidebar-brand"><div class="brand-mark small"><span></span></div><strong>SavePilot</strong></div>
      <button class="nav active"><span>⌁</span>审核队列 <b>${queue.items.length}</b></button>
      <div class="queue">${queueMarkup()}</div>
      <div class="sidebar-bottom"><button class="nav" id="scan">↻　${scanning ? "扫描中…" : "扫描现有文件"}</button><button class="nav" id="settings">⚙　设置</button></div>
    </aside>
    <main class="workspace"><div class="topbar"><span class="status-dot"></span><span>后台监听中</span><button class="update-badge" id="show-update" ${availableUpdate ? `title="下载 ${escapeHtml(availableUpdate.version)}"` : "hidden"}><i></i>新版本</button><button class="icon-button" id="refresh-doctor" title="检查增强功能">✦</button></div>${detailView(selected)}</main>
    <dialog id="settings-dialog"><form method="dialog"><header><h2>设置</h2><button value="close" aria-label="关闭">×</button></header>
      <label>监听文件夹</label><div class="settings-list">${settings.watched.map(path => `<span>${escapeHtml(path)}<button type="button" data-remove-watch="${escapeHtml(path)}">移除</button></span>`).join("")}</div><button type="button" class="secondary" id="settings-add-watch">添加…</button>
      <label>归档根目录</label><div class="settings-list">${settings.roots.map(path => `<span>${escapeHtml(path)}<button type="button" data-remove-root="${escapeHtml(path)}">移除</button></span>`).join("")}</div><button type="button" class="secondary" id="settings-add-root">添加…</button>
      <label class="toggle"><input type="checkbox" id="autostart" ${settings.launchAtLogin ? "checked" : ""}> 登录系统时启动</label>
      <div class="enhancement"><strong>高级识别</strong><span>${doctor?.ollama.available ? `Ollama 已连接${doctor.ollama.models.length ? ` · ${doctor.ollama.models.length} 个模型` : ""}` : "Ollama 未连接（可选）"}</span><span>PDF ${doctor?.pdf ? "可用" : "基础模式"} · OCR ${doctor?.ocr ? "可用" : "未安装"}</span></div>
      <div class="dialog-actions"><div><button type="button" class="secondary" id="reindex">更新文件夹主题</button><button type="button" class="ghost compact" id="check-update">${checkingUpdate ? "检查中…" : "检查更新"}</button></div><button class="primary" value="close">完成</button></div>
    </form></dialog>
    <dialog id="update-dialog"><form method="dialog"><header><div><p class="eyebrow">UPDATE AVAILABLE</p><h2>发现新版本 ${availableUpdate ? escapeHtml(availableUpdate.version) : ""}</h2></div><button value="close" aria-label="关闭">×</button></header>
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
  document.querySelector("#scan-empty")?.addEventListener("click", () => void scanExisting());
  document.querySelector("#confirm")?.addEventListener("click", () => void decideSelected(false));
  document.querySelector("#dismiss")?.addEventListener("click", () => void decideSelected(true));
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
