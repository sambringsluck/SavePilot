from __future__ import annotations

import html
import json
import math
import mimetypes
import os
import platform
import re
import shutil
import zipfile
from collections import Counter
from dataclasses import asdict, dataclass
from functools import cached_property
from itertools import chain
from pathlib import Path
from typing import Iterable


TEXT_EXTENSIONS = {
    ".txt", ".md", ".markdown", ".csv", ".tsv", ".json", ".jsonl", ".yaml", ".yml",
    ".toml", ".xml", ".html", ".htm", ".css", ".js", ".jsx", ".ts", ".tsx", ".swift",
    ".py", ".rb", ".go", ".rs", ".java", ".kt", ".c", ".h", ".cpp", ".hpp", ".cs",
    ".php", ".sh", ".zsh", ".fish", ".sql", ".log", ".ini", ".conf", ".tex", ".rtf",
}
PROFILE_EXTENSIONS = TEXT_EXTENSIONS | {".pdf", ".docx", ".pptx", ".xlsx"}

STOP_WORDS = {
    "the", "and", "for", "with", "from", "that", "this", "are", "was", "were", "have", "has",
    "into", "file", "document", "page", "http", "https", "com", "www", "model", "article",
    "chapter", "section", "part", "version", "content", "type", "role", "message", "response",
    "export", "scan", "scanned", "img", "image",
    "author", "unknown", "final", "draft", "copyright", "footer", "header", "generated",
    "of", "to", "in", "is", "it", "as", "an", "be", "by", "on", "or", "not", "you", "your",
    "do", "like", "will", "can", "may", "we", "our", "they", "their", "which", "what", "when",
    "where", "who", "how", "why", "also", "than", "then", "all", "any", "each", "other", "more",
    "most", "some", "such", "only", "same", "too", "very", "after", "before", "because", "about",
    "between", "through", "during", "under", "over", "again", "once", "first", "later", "however",
    "therefore", "thus", "still", "even", "much", "many", "make", "makes", "made", "give", "gives",
    "show", "shows", "use", "used", "using", "try", "believe", "think", "know", "learn", "read",
    "reading", "way", "ways", "people", "person", "information", "claim", "claims", "answer",
    "conversation", "user", "assistant", "situation", "method", "tools", "new", "bad", "wrong", "correct", "simple",
    "common", "times", "piece", "behind", "quite", "的", "了", "和", "与", "及", "是", "在", "为",
    "对", "将", "中", "有", "一个", "文件", "文档", "内容", "什么", "为什么", "不同", "重要", "问题",
    "可以", "这个", "没有", "进行", "以及", "通过", "需要",
}

SUBJECTS = {
    "物理": (["physics", "ap physics", "物理"], ["mechanics", "force", "motion", "energy", "momentum", "gauss", "flux", "electric", "magnetism", "力学", "电磁", "动量"]),
    "数学": (["mathematics", "math", "数学", "calculus", "微积分"], ["algebra", "geometry", "derivative", "integral", "theorem", "matrix", "vector", "代数", "几何", "导数", "积分", "矩阵"]),
    "统计": (["statistics", "statistical", "统计学", "统计"], ["probability", "regression", "distribution", "hypothesis", "variance", "bayes", "概率", "回归", "分布", "方差"]),
    "经济学": (["economics", "microeconomics", "macroeconomics", "经济学", "微观经济", "宏观经济"], ["market", "supply", "demand", "utility", "inflation", "gdp", "elasticity", "equilibrium", "市场", "供给", "需求", "效用", "均衡"]),
    "计算机": (["computer science", "computing", "计算机科学", "计算机"], ["algorithm", "data structure", "programming", "database", "network", "machine learning", "算法", "数据结构", "编程", "数据库"]),
    "化学": (["chemistry", "化学"], ["molecule", "reaction", "organic", "compound", "acid", "base", "分子", "反应", "有机", "化合物", "酸碱"]),
    "生物": (["biology", "biological", "生物学", "生物"], ["cell", "genetics", "evolution", "ecology", "dna", "protein", "细胞", "遗传", "进化", "生态"]),
    "地理": (
        ["geography", "地理"],
        ["water cycle", "moisture transport", "surface runoff", "ocean salinity", "ocean current",
         "watershed", "hydrology", "river basin", "geomorphology", "landform", "karst", "erosion",
         "deposition", "plate tectonics", "monsoon", "cartography", "latitude", "longitude",
         "population density", "population pyramid", "urbanisation", "urbanization",
         "水循环", "水汽输送", "地表径流", "洋流", "海洋盐度", "海水盐度", "流域", "地貌", "喀斯特",
         "流水侵蚀", "风沙堆积", "板块构造", "季风", "等高线", "经纬度", "人口密度", "人口迁移", "城市化", "城镇化"],
    ),
    "历史": (["history", "historical", "world history", "global history", "历史", "世界史", "通史"], ["civilization", "empire", "ancient", "medieval", "revolution", "dynasty", "文明", "帝国", "古代", "革命", "王朝"]),
    "语言": (["language", "lang", "linguistics", "english", "chinese", "语言", "英语", "语文"], ["grammar", "vocabulary", "reading", "writing", "literature", "syntax", "语法", "词汇", "阅读", "写作"]),
}

GEOGRAPHY_LESSON_SIGNALS = (
    "必修", "选修", "课程标准", "课标", "单元练习", "试卷", "试题", "习题", "课后作业", "练习题", "讲义", "课件", "教材", "参考答案",
    "lesson", "worksheet", "exam", "homework", "learning objectives",
)

OPERATIONAL_REPORT_SIGNALS = (
    "工程验收", "竣工验收", "检修记录", "调试记录", "维修工单", "commissioning report",
    "maintenance report", "inspection report",
)

GENERAL_CATEGORIES = {
    "工作": ["interview", "resume", "meeting", "proposal", "client", "面试", "简历", "会议", "客户"],
    "财务": ["finance", "invoice", "portfolio", "investment", "bank", "tax", "金融", "投资", "发票", "银行"],
    "合同与法律": ["contract", "agreement", "legal", "signature", "合同", "协议", "法律", "签署"],
    "医疗": ["medical", "diagnosis", "patient", "hospital", "医疗", "诊断", "患者", "医院"],
    "旅行": ["travel", "flight", "hotel", "itinerary", "旅行", "航班", "酒店", "行程"],
    "代码": ["source code", "algorithm", "repository", "function", "class", "代码", "算法", "函数"],
}

RELATIONSHIP_SIGNATURES = [
    (
        "数学建模进阶课",
        [
            ["投资组合", "资产配置", "portfolio", "asset allocation"],
            ["风险", "波动率", "标准差", "risk", "volatility", "standard deviation"],
            ["收益", "回报", "return", "expected return"],
            ["最优", "优化", "约束", "模型", "optimal", "optimization", "constraint", "markowitz"],
            ["股票", "资产", "银行", "stock", "asset", "bank"],
        ],
        4, None,
    ),
    (
        "IEO经济学竞赛",
        [
            ["ieo", "international economics olympiad", "国际经济学奥林匹克"],
            ["微观经济", "宏观经济", "microeconomics", "macroeconomics"],
            ["题库", "选拔赛", "真题", "problem set", "competition"],
            ["经济学", "economics", "供给", "需求", "supply", "demand"],
        ],
        3, 0,  # Require the competition identity as well as subject evidence.
    ),
]


@dataclass(slots=True)
class ExtractedContent:
    text: str
    kind: str
    summary: str
    signals: list[str]


@dataclass
class FolderProfile:
    path: str
    weights: dict[str, float]
    sampled_files: int
    coherence: float
    extensions: list[str]

    @cached_property
    def folder(self) -> Path:
        return Path(self.path)

    @cached_property
    def label_terms(self) -> frozenset[str]:
        return frozenset(tokens(self.folder.name))


@dataclass(slots=True)
class Suggestion:
    source: str
    destination: str
    proposed_file_name: str
    reason: str
    confidence: float
    creates_folder: bool

    @property
    def changes_name(self) -> bool:
        return Path(self.source).name != self.proposed_file_name

    @property
    def changes_folder(self) -> bool:
        return Path(self.source).resolve().parent != Path(self.destination).resolve()

    @property
    def review_label(self) -> str:
        if self.changes_folder:
            return f"目录匹配度 {self.confidence:.0%}"
        return "仅建议改名" if self.changes_name else "保留原位"


@dataclass(slots=True)
class DocumentRelationship:
    score: float
    shared_terms: list[str]
    topic_name: str | None
    evidence: list[str]


def _read_limited(path: Path, limit: int = 4_000_000) -> str:
    with path.open("rb") as stream:
        data = stream.read(limit)
    for encoding in ("utf-8", "utf-16", "latin-1"):
        try:
            return data.decode(encoding)
        except UnicodeDecodeError as error:
            # A bounded UTF-8/16 read may end inside the last code point.
            if len(data) == limit and error.end == limit and error.reason in {"unexpected end of data", "truncated data"}:
                return data[:error.start].decode(encoding)
        except UnicodeError:
            continue
    return ""


def _representative_text(value: str, limit: int = 20_000) -> str:
    if len(value) <= limit:
        return value
    # Reserve part of the limit for delimiters so the final bound keeps the tail sample.
    windows = ((0.00, 5200), (0.25, 3400), (0.50, 3800), (0.75, 3400), (1.00, 3400))
    parts: list[str] = []
    for position, length in windows:
        start = max(0, len(value) - length) if position == 1.0 else int((len(value) - length) * position)
        parts.append(value[start:start + length])
    return "\n\n[layered sample]\n\n".join(parts)


def _strip_markup(value: str) -> str:
    value = re.sub(r"^---\s.*?\s---\s", " ", value, count=1, flags=re.S)
    value = re.sub(r"```.*?```", " ", value, flags=re.S)
    value = re.sub(r"<[^>]+>", " ", value)
    value = re.sub(r"!\[[^]]*]\([^)]*\)", " ", value)
    value = re.sub(r"\[([^]]+)]\([^)]*\)", r"\1", value)
    return value


def _extract_openxml(path: Path) -> str:
    prefixes = {
        ".docx": ("word/document.xml", "word/header", "word/footer"),
        ".pptx": ("ppt/slides/", "ppt/notesSlides/"),
        ".xlsx": ("xl/sharedStrings.xml", "xl/worksheets/"),
    }.get(path.suffix.lower(), ())
    parts: list[str] = []
    try:
        with zipfile.ZipFile(path) as archive:
            for name in archive.namelist():
                if any(name == prefix or name.startswith(prefix) for prefix in prefixes):
                    raw = archive.read(name).decode("utf-8", errors="ignore")
                    parts.append(html.unescape(re.sub(r"<[^>]+>", " ", raw)))
    except (OSError, zipfile.BadZipFile):
        return ""
    return " ".join(parts)


def _extract_pdf(path: Path) -> tuple[str, str]:
    try:
        import logging
        logging.getLogger("pypdf").setLevel(logging.ERROR)
        from pypdf import PdfReader  # type: ignore
    except ImportError:
        return "", "PDF（安装 savepilot[pdf] 后可读取正文）"
    try:
        reader = PdfReader(path)
        count = len(reader.pages)
        indices = sorted({0, 1, count // 4, count // 2, (count * 3) // 4, count - 1})
        text = " ".join((reader.pages[i].extract_text() or "") for i in indices if 0 <= i < count)
        return text, f"PDF / {count} pages"
    except Exception:
        return "", "PDF（读取失败）"


def _extract_image(path: Path) -> tuple[str, list[str]]:
    try:
        from PIL import Image  # type: ignore
        import pytesseract  # type: ignore
        return pytesseract.image_to_string(Image.open(path)), ["Tesseract OCR"]
    except (ImportError, OSError, RuntimeError):
        return "", []


_SENSITIVE_REPLACEMENTS = [
    (
        re.compile(r'''(?i)(["']?(?:access[_-]?token|session[_-]?token|refresh[_-]?token|id[_-]?token|api[_-]?key|client[_-]?secret|authorization|password)["']?\s*:\s*["'])[^"'\r\n]+(["'])'''),
        r"\1[REDACTED]\2",
    ),
    (
        re.compile(r"(?i)\b(access[_-]?token|session[_-]?token|refresh[_-]?token|id[_-]?token|api[_-]?key|client[_-]?secret|authorization|password)\b\s*=\s*[^\s&;]+"),
        r"\1=[REDACTED]",
    ),
    (re.compile(r"(?i)\bBearer\s+[A-Za-z0-9._~+/=\-]{12,}"), "Bearer [REDACTED]"),
    (re.compile(r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"), "[REDACTED_JWT]"),
    (re.compile(r"\bsk-[A-Za-z0-9_-]{12,}\b"), "[REDACTED_API_KEY]"),
]


def _sanitize_sensitive(value: str) -> tuple[str, bool]:
    output, detected = value, False
    for pattern, replacement in _SENSITIVE_REPLACEMENTS:
        output, count = pattern.subn(replacement, output)
        detected = detected or count > 0
    return output, detected


def extract(path: Path) -> ExtractedContent:
    path = path.expanduser().resolve()
    suffix = path.suffix.lower()
    signals: list[str] = []
    kind = mimetypes.guess_type(path.name)[0] or (suffix[1:].upper() if suffix else "unknown")
    text = ""
    try:
        if suffix in TEXT_EXTENSIONS:
            text = _read_limited(path)
            if suffix in {".md", ".markdown", ".html", ".htm"}:
                text = _strip_markup(text)
            signals.append("text")
            if len(text) > 24_000:
                text = _representative_text(text)
                signals.append("layered long-text sample")
        elif suffix in {".docx", ".pptx", ".xlsx"}:
            text = _extract_openxml(path)
            signals.append("OpenXML")
        elif suffix == ".pdf":
            text, kind = _extract_pdf(path)
            if text:
                signals.append("PDF text")
        elif suffix in {".png", ".jpg", ".jpeg", ".tif", ".tiff", ".bmp", ".webp"}:
            text, image_signals = _extract_image(path)
            signals.extend(image_signals)
    except OSError:
        pass
    text = re.sub(r"\s+", " ", text).strip()
    if not text:
        text = f"{path.stem} {suffix} {kind}"
        signals.append("metadata fallback")
    text, sensitive = _sanitize_sensitive(text)
    text = _representative_text(text)[:20_000]
    if sensitive:
        signals.append("敏感凭证值已隐藏")
        summary = "检测到敏感账号凭证或会话令牌；具体值已自动隐藏。请勿分享，并考虑撤销相关会话。"
    else:
        summary = text[:260]
    return ExtractedContent(text=text, kind=kind, summary=summary, signals=sorted(set(signals)))


def tokens(text: str) -> list[str]:
    result: list[str] = []
    for raw in re.findall(r"[a-zA-Z][a-zA-Z0-9']+|[\u3400-\u9fff]+", text.lower()):
        if raw in STOP_WORDS:
            continue
        if not raw.isascii() and len(raw) > 4:
            result.extend(raw[i:i + 2] for i in range(len(raw) - 1))
        elif len(raw) >= 2:
            result.append(raw)
    return result


def _contains(signal: str, evidence: str, token_set: set[str]) -> bool:
    return signal in evidence if (" " in signal or not signal.isascii()) else signal in token_set


def _geography_course_name(label: str) -> bool:
    name = label.strip().casefold()
    if "地理" in name:
        return bool(re.fullmatch(
            r"(?:高中|初中|高[一二三]|初[一二三]|大学|ap|ib)?(?:自然|人文)?地理(?:学)?"
            r"(?:课程|课件|讲义|笔记|资料|复习|教材|习题|必修|选修|[一二三四五六0-9 ])*", name))
    if "geography" not in name:
        return False
    words = re.findall(r"[^\W_]+", name)
    allowed = {"ap", "ib", "igcse", "gcse", "a", "level", "hl", "sl", "physical", "human",
               "world", "regional", "geography", "course", "notes", "grade"}
    return "geography" in words and all(word in allowed or word.isdecimal() for word in words)


def _geography_destination(folders: Iterable[Path], roots: list[Path], evidence: str) -> Path | None:
    candidates = set(folders)
    root_set = set(roots)
    broad_names = ("地理", "Geography", "地理学")
    # Direct general folders can already exist even if a cached index omitted them.
    for root in roots:
        for name in broad_names:
            direct = root / name
            if direct.is_dir() and _intent_compatible(direct.resolve(), root_set, evidence):
                return direct
    broad = [folder for folder in candidates if folder.name.casefold() in {"地理", "geography", "地理学"}]
    if len(broad) == 1:
        return broad[0]
    if len(candidates) == 1:
        return next(iter(candidates))

    # Topic vocabulary alone doesn't identify the user's course. A course label
    # appearing in the document can distinguish otherwise comparable folders.
    explicit = []
    for folder in candidates:
        name = folder.name.casefold()
        if folder in broad:
            continue
        labels = (name,)
        if name in {"自然地理", "physical geography"}:
            labels = ("自然地理", "physical geography")
        elif name in {"人文地理", "human geography"}:
            labels = ("人文地理", "human geography")
        for label in labels:
            pattern = re.escape(label)
            if label.isascii():
                pattern = r"(?<![a-z0-9])" + pattern + r"(?![a-z0-9])"
            if re.search(pattern, evidence):
                explicit.append(folder)
                break
    return explicit[0] if len(explicit) == 1 else None


# English single-word signals are exact token matches. Multi-word labels
# intentionally retain their substring behavior, including the plural variants.
_ENGLISH_SIGNALS = {term for aliases, keywords in SUBJECTS.values() for term in (*aliases, *keywords)
                    if term.isascii()}
_ENGLISH_SIGNALS.update(term + "s" for term in SUBJECTS["地理"][1] if term.isascii())
_SUBJECT_PHRASES = tuple(term for term in _ENGLISH_SIGNALS if " " in term)


def classify_subject(title: str, body: str) -> tuple[str, float, list[str]] | None:
    title_l, body_l = title.lower(), body.lower()
    # Only ASCII single-word signals use token lookup here. Non-Latin
    # subjects and phrases are tested against the original text directly.
    title_tokens = set(re.findall(r"[a-z][a-z0-9']+", title_l)) - STOP_WORDS
    body_tokens = set(re.findall(r"[a-z][a-z0-9']+", body_l)) - STOP_WORDS
    if (title_l.isascii() and body_l.isascii() and _ENGLISH_SIGNALS.isdisjoint(title_tokens)
            and _ENGLISH_SIGNALS.isdisjoint(body_tokens)
            and not any(term in title_l or term in body_l for term in _SUBJECT_PHRASES)):
        return None
    ranked: list[tuple[str, float, list[str], bool, bool]] = []
    for subject, (aliases, keywords) in SUBJECTS.items():
        score, hits, title_alias, body_alias = 0.0, set(), False, False
        alias_norm = set(aliases)
        # A site location in a maintenance report is not a geography subject label.
        alias_title = title_l.replace("地理位置", "") if subject == "地理" else title_l
        alias_body = body_l.replace("地理位置", "") if subject == "地理" else body_l
        for alias in aliases:
            if _contains(alias, alias_title, title_tokens):
                score += 5.0; hits.add(alias); title_alias = True
            elif _contains(alias, alias_body, body_tokens):
                score += 2.8; hits.add(alias); body_alias = True
        for keyword in keywords:
            if keyword in alias_norm:
                continue
            in_title = _contains(keyword, title_l, title_tokens)
            found = in_title or _contains(keyword, body_l, body_tokens)
            if not found and subject == "地理" and keyword.isascii():
                # Accept regular English plurals such as landforms and ocean currents.
                in_title = _contains(keyword + "s", title_l, title_tokens)
                found = in_title or _contains(keyword + "s", body_l, body_tokens)
            if found:
                score += 1.8 if in_title else 1.0
                hits.add(keyword)
        if subject == "地理" and not (title_alias and _geography_course_name(title_l)):
            required_topics = 1 if title_alias or body_alias else 2
            if len(hits - alias_norm) < required_topics or any(term in title_l for term in OPERATIONAL_REPORT_SIGNALS):
                continue
            lesson = next((term for term in GEOGRAPHY_LESSON_SIGNALS if _contains(term, title_l, title_tokens)), None)
            if lesson is None:
                lesson = next((term for term in GEOGRAPHY_LESSON_SIGNALS if _contains(term, body_l, body_tokens)), None)
            if lesson is None:
                continue
            hits.add(lesson)
            score += 2.0
        ranked.append((subject, score, sorted(hits), title_alias, body_alias))
    ranked.sort(key=lambda item: item[1], reverse=True)
    best, second = ranked[0], ranked[1]
    enough = best[1] >= 4.0 if best[3] else (len(best[2]) >= 2 and best[1] >= 3.8 if best[4] else len(best[2]) >= 3 and best[1] >= 3.0)
    margin = best[1] - second[1]
    if not enough or margin < 1.0:
        return None
    return best[0], min(0.97, 0.58 + best[1] * 0.045 + margin * 0.035), best[2][:8]


def _low_information_name(stem: str) -> bool:
    value = stem.strip().lower()
    return bool(
        re.fullmatch(r"(?:hw|homework|assignment)[ _-]*\d{0,3}", value)
        or re.fullmatch(r"(?:untitled|document|doc|scan|scanned|image|img|download|file|未命名|新建文档|无标题|無標題|文档|文檔|扫描件?|掃描件?|图片|圖片|文件|下载|下載)[ _-]*\d{0,6}", value)
        or value.isdigit()
    )


# Destination labels are user-facing directory names; the suggested filename
# can use a different language from that directory.
_ENGLISH_SUBJECTS = {
    "物理": "Physics", "数学": "Mathematics", "统计": "Statistics", "经济学": "Economics",
    "计算机": "Computer Science", "化学": "Chemistry", "生物": "Biology",
    "地理": "Geography", "历史": "History", "语言": "Language",
}

def _seminar_heading(text: str) -> bool:
    # Plain PDF and OpenXML text can lose its line breaks during extraction.
    # Require the event in the heading plus an independent event detail.
    heading = re.split(r"[.!?。！？\n]", text.strip(), maxsplit=1)[0][:120].casefold()
    if not re.search(r"\bseminar\b|研[讨討][会會]", heading):
        return False
    if re.search(r"\b(?:receipt|invoice|paid|worksheet|lecture notes|homework|textbook|minutes|exam|attend(?:ed)?|cites?|cited)\b"
                 r"|会议纪要|会议记录|提及|收据|收據|发票|讲义|講義|作业|引用|参加了|参加过", heading):
        return False
    if re.match(r"^(?:(?:research|departmental|academic|weekly) )?seminar(?:$|\s+(?:on|in|programme?|program|announcement|invitation|agenda)\b|\s*[:：])"
                r"|^(?:学术|學術|专题|專題)?研[讨討][会會](?:$|通知|邀请|議程|议程|[:：])", heading):
        return True
    english = re.match(r"^(?:[a-z-]+ ){1,5}seminar(?=$|\s*[:–—-]|\s+(?:on|series|agenda|speaker|venue|keynote|presenter|registration|invitation)\b)", heading)
    chinese = re.match(r"^[\u4e00-\u9fff]{1,14}研[讨討][会會](?=$|[：:丨｜·—]|\s*(?:主讲|讲者|议程|通知|邀请|报告人|报名))", heading)
    return bool((english or chinese) and re.search(
        r"\b(?:speaker|venue|keynote|agenda|presenter|registration)\b|主讲|讲者|议程|举办地点|报告人|报名", text[:650], re.I))


def suggest_filename(path: Path, content: ExtractedContent, subject: str | None, separator: str = "_") -> str | None:
    if not _low_information_name(path.stem):
        return None
    body = (content.text.strip() or content.summary)[:4000]
    evidence = f"{path.stem} {body}".casefold()
    han = len(re.findall(r"[\u3400-\u9fff]", body))
    english = len(re.findall(r"[a-z]+", body, re.I)) > han // 2
    if "敏感凭证值已隐藏" in content.signals:
        label = "Sensitive Credentials_Do Not Share" if english else "敏感账号凭证_请勿分享"
        return label + path.suffix
    parts: list[str] = []
    seminar = _seminar_heading(body)
    if seminar:
        parts.append("Seminar" if english else "研讨会")
    elif subject:
        course = _ENGLISH_SUBJECTS.get(subject, subject) if english else subject
        if subject == "物理" and ("ap physics c" in evidence or "ap物理c" in evidence):
            course = "AP Physics C" if english else "AP物理C"
        parts.append(course)
        if subject == "物理":
            if any(term in evidence for term in ("mechanics", "mech-", "力学")):
                parts.append("Mechanics" if english else "力学")
            elif any(term in evidence for term in ("electric", "gauss", "电磁")):
                parts.append("Electromagnetism" if english else "电磁学")
        match = re.search(r"(?:\bhw|homework|作业)[ #_-]*(\d{1,3})", evidence)
        if match:
            parts.append(f"Homework {match.group(1)}" if english else f"作业{match.group(1)}")
        elif "homework" in evidence or "作业" in evidence:
            parts.append("Homework" if english else "作业")
        elif any(term in evidence for term in ("textbook", "chapter", "教材")):
            parts.append("Textbook" if english else "教材")
        elif "lecture" in evidence or "讲义" in evidence:
            parts.append("Lecture Notes" if english else "讲义")
        else:
            parts.append("Study Materials" if english else "学习资料")
    else:
        descriptors = [
            ("发票", "Invoice", ["invoice", "invoice number", "amount due", "tax", "发票", "税额", "价税合计"], 2),
            ("收据", "Receipt", ["receipt", "paid", "total", "purchase", "收据", "已付", "小票"], 2),
            ("会议记录", "Meeting Minutes", ["meeting minutes", "attendees", "agenda", "action items", "会议纪要", "参会人", "待办"], 2),
            ("面试记录", "Interview Notes", ["interview", "candidate", "hiring", "resume", "面试", "候选人", "简历"], 2),
            ("合同", "Contract", ["agreement", "contract", "parties", "signature", "terms", "合同", "协议", "签署"], 3),
            ("行程单", "Itinerary", ["itinerary", "flight", "hotel", "booking", "行程", "航班", "酒店", "预订"], 3),
            ("医疗报告", "Medical Report", ["diagnosis", "patient", "hospital", "prescription", "诊断", "患者", "医院", "处方"], 3),
        ]
        ranked = sorted(((en if english else zh, sum(term in evidence for term in terms), minimum)
                         for zh, en, terms, minimum in descriptors), key=lambda x: x[1], reverse=True)
        if ranked[0][1] < ranked[0][2] or ranked[0][1] == ranked[1][1]:
            return None
        parts.append(ranked[0][0])
    if seminar or not subject:
        date = re.search(r"(?<!\d)(20\d{2})[-/.年](\d{1,2})[-/.月](\d{1,2})(?!\d)", evidence)
        if date:
            parts.append(f"{date.group(1)}-{int(date.group(2)):02d}-{int(date.group(3)):02d}")
    base = re.sub(r"[\\/:\x00-\x1f]", "_", separator.join(parts)).strip(" .")[:90]
    proposed = base + path.suffix
    return None if proposed.casefold() == path.name.casefold() else proposed


def _vector(counter: Counter[str]) -> dict[str, float]:
    values = {key: 1.0 + math.log(max(1, value)) for key, value in counter.items()}
    norm = math.sqrt(sum(value * value for value in values.values())) or 1.0
    return {key: value / norm for key, value in values.items()}


def _cosine(lhs: dict[str, float], rhs: dict[str, float]) -> float:
    small, large = (lhs, rhs) if len(lhs) <= len(rhs) else (rhs, lhs)
    return sum(value * large.get(key, 0.0) for key, value in small.items())


def document_relationship(
    left_name: str,
    left_text: str,
    right_name: str,
    right_text: str,
) -> DocumentRelationship | None:
    """Compare files without trusting their current directory labels.

    Structured topic signatures are allowed to connect a pair. Generic lexical
    similarity is returned for graph construction, but callers should require a
    component of at least three files before moving anything on that evidence.
    """
    left = " ".join(f"{Path(left_name).stem} {left_text}".casefold().split())
    right = " ".join(f"{Path(right_name).stem} {right_text}".casefold().split())
    for topic, groups, minimum, identity_group in RELATIONSHIP_SIGNATURES:
        left_groups = {index for index, group in enumerate(groups) if any(term.casefold() in left for term in group)}
        right_groups = {index for index, group in enumerate(groups) if any(term.casefold() in right for term in group)}
        shared_groups = left_groups & right_groups
        if identity_group is not None and identity_group not in shared_groups:
            if identity_group not in left_groups | right_groups:
                continue
            partner = right if identity_group in left_groups else left
            if not any(term in partner for term in ("competition", "选拔赛", "真题")):
                continue
        if len(shared_groups) >= minimum:
            evidence = [next((term for term in groups[index] if term.casefold() in left and term.casefold() in right), groups[index][0]) for index in sorted(shared_groups)]
            return DocumentRelationship(min(.97, .76 + len(shared_groups) * .04), evidence[:8], topic, ["structured topic signature", "cross-folder content relation"])

    left_counts, right_counts = Counter(tokens(left)), Counter(tokens(right))
    shared = set(left_counts) & set(right_counts)
    if len(shared) < 4: return None
    containment = len(shared) / max(1, min(len(left_counts), len(right_counts)))
    jaccard = len(shared) / max(1, len(set(left_counts) | set(right_counts)))
    cosine = _cosine(_vector(left_counts), _vector(right_counts))
    score = cosine * .50 + containment * .34 + jaccard * .16
    if score < .34: return None
    ranked = sorted(shared, key=lambda term: left_counts[term] + right_counts[term], reverse=True)
    return DocumentRelationship(min(.90, score), ranked[:8], None, ["content terms", "file-level cosine similarity"])


def _project_label(value: str) -> str:
    words = re.sub(r"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", " ", value)
    return re.sub(r"[\W_]+", " ", words.casefold()).strip()


def _research_deliverable(path: Path, content: ExtractedContent) -> bool:
    # Use document evidence, never extraction metadata or a generic “Final” name.
    title = _project_label(path.stem)
    opening = content.text[:900].casefold()
    defense = r"\b(?:(?:research|thesis|project|dissertation) defen[cs]e|thesis submission)\b|(?:研究|论文|项目|课题)答辩"
    classroom = r"\b(?:lesson|worksheet|homework|problem set|practice problems|exam|examination|lecture notes|training|(?:problem|question) \d+)\b|(?:课件|教案|讲义|试卷|习题|例题|真题|练习|培训|备考|课程标准)"
    award = r"\b(?:award|prize|competition|contest|conference)\b|(?:科研奖|研究奖|竞赛|大奖|奖项|参赛|申报)"
    delivery = r"\b(?:beamer|defen[cs]e|manuscript|submission|presentation)\b|(?:答辩|参赛论文|投稿|研究汇报)"
    named_defense = re.search(defense, title)
    content_defense = re.search(defense, opening)
    event = re.search(award, title)
    if not (named_defense or content_defense or event) or re.search(classroom, title):
        return False
    if named_defense:
        return True
    if re.search(classroom, opening):
        return bool(content_defense and not re.search(r"\b(?:ap|ib|igcse|course)\b|课堂|课程", title))
    if content_defense:
        return True
    if re.search(delivery, title):
        return True
    # A competition “paper” may simply be an exam. The ambiguous format
    # needs independent research evidence before it supersedes coursework.
    return bool(re.search(r"\bpaper\b|论文", title) and re.search(
        r"\b(?:research|abstract|our contribution|we propose)\b|研究|摘要", title + " " + opening))


def _research_destination(path: Path, roots: list[Path], profiles: list[FolderProfile]) -> Path | None:
    title = _project_label(path.stem)
    root_set = set(roots)
    # A project may be a selected root, an indexed folder's ancestor, or an
    # empty top-level directory which has no examples in the topic index yet.
    folders = set(roots)
    for profile in profiles:
        folder = profile.folder
        if not any(folder.is_relative_to(root) for root in roots):
            continue
        for parent in (folder, *folder.parents):
            if parent in folders:
                break
            folders.add(parent)
    def subfolders(parent: Path) -> list[Path]:
        try:
            return [p for p in parent.iterdir() if not p.name.startswith(".") and p.is_dir()]
        except OSError:
            return []

    groups = {"projects", "research projects", "competitions", "awards", "研究项目", "科研项目", "竞赛项目", "竞赛"}
    for root in roots:
        for folder in subfolders(root):
            folders.add(folder)
            if _project_label(folder.name) in groups and folder.resolve().is_relative_to(root):
                folders.update(subfolders(folder))
    candidates: dict[Path, bool] = {}
    qualifiers = r"\b(?:award|prize|competition|contest|submission|project|research|final|beamer|slides|presentations?|defen[cs]e|papers?|archive|materials|files|documents|work|team|ap|ib|20\d\d)\b|(?:研究项目|科研项目|竞赛项目|竞赛|研究奖|科研奖|奖项|项目|研究|申报|参赛|答辩|论文|归档|资料|材料|文件|课程|学习)"
    academic = {label for subject, (aliases, topics) in SUBJECTS.items() for label in (subject, *aliases, *topics)}
    def identity_of(value: str) -> str:
        return " ".join(re.sub(qualifiers, " ", value).split())

    def in_title(identity: str) -> bool:
        return bool(identity and re.search(r"(?<![a-z0-9])" + re.escape(identity) + r"(?![a-z0-9])", title))

    def compatible(folder: Path) -> bool:
        for parent in (folder, *folder.parents):
            if _protected_anchor(parent.name) and _project_label(parent.name) not in groups:
                anchor = identity_of(_project_label(parent.name))
                if anchor and not in_title(anchor):
                    return False
            if parent in root_set:
                return True
        return False

    for folder in folders:
        label = _project_label(folder.name)
        identity = identity_of(label)
        if len(identity) < 2 or identity.isnumeric() or identity in academic or identity in STOP_WORDS or label in groups:
            continue
        if not in_title(identity):
            continue
        if not folder.is_dir():
            continue
        try:
            actual = folder.resolve()
        except (OSError, RuntimeError):
            continue
        if _project_label(actual.name) == label and compatible(actual):
            # A complete folder name in the filename outranks matching a
            # shortened project name; unresolved ties require user review.
            candidates[actual] = in_title(label)
    exact = [folder for folder, literal in candidates.items() if literal]
    winners = exact or list(candidates)
    return winners[0] if len(winners) == 1 else None


def specific_project_topic(path: Path, content: ExtractedContent) -> str | None:
    if _geography_course_name(path.stem):
        return None
    evidence = " ".join(f"{path.stem} {content.summary} {content.text[:12000]}".casefold().split())
    ignored = {
        "PDF", "DOC", "DOCX", "PPT", "PPTX", "XLS", "XLSX", "TXT",
        "FINAL", "DRAFT", "COPY", "HW", "HOMEWORK", "ANSWERS", "SENIOR", "JUNIOR",
        "AP", "IB", "IGCSE", "GCSE", "HL", "SL",
    }
    acronym = next((
        token.upper() for token in re.findall(r"[A-Za-z][A-Za-z0-9]{1,7}", path.stem)
        if token == token.upper() and token.upper() not in ignored
    ), None)
    subject_match = classify_subject(path.stem, f"{content.summary} {content.text[:12000]}") if acronym else None
    if subject_match and subject_match[1] >= .82:
        if any(term in evidence for term in ("olympiad", "competition", "contest", "practice", "problem set", "竞赛", "比赛", "题库", "真题")):
            purpose = "竞赛"
        elif any(term in evidence for term in ("research", "study", "paper", "研究", "论文")):
            purpose = "研究"
        elif any(term in evidence for term in ("course", "class", "lesson", "homework", "课程", "课堂", "作业")):
            purpose = "课程"
        else:
            purpose = "项目"
        return f"{acronym}{subject_match[0]}{purpose}"
    for topic, groups, minimum, identity_group in RELATIONSHIP_SIGNATURES:
        matched = {i for i, group in enumerate(groups) if any(term.casefold() in evidence for term in group)}
        if len(matched) >= minimum and (identity_group is None or identity_group in matched):
            return topic
    return None


def strong_content_intent(content: ExtractedContent) -> tuple[str, float] | None:
    if "敏感凭证值已隐藏" in content.signals:
        return "敏感资料", .99
    evidence = f"{content.summary} {content.text[:8000]}".casefold()
    descriptors = [
        ("合同与法律", ["agreement", "contract", "parties", "signature", "terms", "legal terms", "合同", "协议", "签署", "当事人"], 3),
        ("医疗", ["diagnosis", "patient", "hospital", "prescription", "medical record", "诊断", "患者", "医院", "处方", "病历"], 3),
        ("收据", ["receipt", "purchase", "paid", "amount", "merchant", "收据", "小票", "已付", "商户"], 3),
        ("旅行", ["itinerary", "flight", "hotel", "booking", "visa", "行程", "航班", "酒店", "预订", "签证"], 4),
    ]
    ranked = sorted(((name, [term for term in terms if term in evidence], minimum) for name, terms, minimum in descriptors), key=lambda item: len(item[1]), reverse=True)
    if not ranked or len(ranked[0][1]) < ranked[0][2] or (len(ranked) > 1 and len(ranked[0][1]) == len(ranked[1][1])):
        return None
    return ranked[0][0], min(.96, .78 + len(ranked[0][1]) * .04)


def build_profile(folder: Path, limit: int = 18) -> FolderProfile | None:
    try:
        files = [item for item in folder.iterdir() if item.is_file() and item.suffix.lower() in PROFILE_EXTENSIONS and item.stat().st_size <= 80_000_000]
    except OSError:
        return None
    files.sort(key=lambda item: item.stat().st_mtime, reverse=True)
    files = files[:limit]
    if not files:
        return None
    counters = [Counter(tokens(f"{path.stem} {extract(path).text[:8000]}")) for path in files]
    vectors = [_vector(counter) for counter in counters]
    if len(vectors) == 1:
        dominant, coherence = [0], 1.0
    else:
        medoid = max(range(len(vectors)), key=lambda i: sum(_cosine(vectors[i], other) for other in vectors))
        similarities = [_cosine(vector, vectors[medoid]) for vector in vectors]
        dominant_count = max(2, math.ceil(len(vectors) * 0.6))
        dominant = sorted(range(len(vectors)), key=lambda i: similarities[i], reverse=True)[:dominant_count]
        pairs = [_cosine(vectors[a], vectors[b]) for pos, a in enumerate(dominant) for b in dominant[pos + 1:]]
        coherence = sum(pairs) / len(pairs) if pairs else 1.0
    combined = Counter(tokens(folder.name))
    for index in dominant: combined.update(counters[index])
    weights = _vector(Counter(dict(combined.most_common(360))))
    return FolderProfile(str(folder.resolve()), weights, len(files), coherence, sorted({p.suffix.lower() for p in files}))


def discover_profiles(roots: Iterable[Path], depth: int = 2) -> list[FolderProfile]:
    profiles: list[FolderProfile] = []
    seen: set[Path] = set()
    for raw_root in roots:
        root = raw_root.expanduser().resolve()
        if not root.is_dir(): continue
        candidates = [root]
        for current, directories, _ in os.walk(root):
            current_path = Path(current)
            level = len(current_path.relative_to(root).parts)
            directories[:] = [name for name in directories if not name.startswith(".") and name not in {"node_modules", ".git", "Library"}]
            if level >= depth: directories[:] = []
            candidates.extend(current_path / name for name in directories)
        for folder in candidates:
            folder = folder.resolve()
            if folder in seen or not folder.is_relative_to(root): continue
            seen.add(folder)
            profile = build_profile(folder)
            if profile:
                profiles.append(profile)
            elif _geography_course_name(folder.name):
                profiles.append(FolderProfile(str(folder), {}, 0, 0.0, []))
    return profiles


def data_directory() -> Path:
    if os.name == "nt":
        base = Path(os.getenv("APPDATA", Path.home() / "AppData/Roaming"))
    elif platform.system() == "Darwin":
        base = Path.home() / "Library/Application Support"
    else:
        base = Path(os.getenv("XDG_DATA_HOME", Path.home() / ".local/share"))
    return base / "SavePilot"


def save_profiles(profiles: list[FolderProfile]) -> Path:
    target = data_directory() / "cross-platform-index-v1.json"
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps([asdict(profile) for profile in profiles], ensure_ascii=False, indent=2), encoding="utf-8")
    return target


def load_profiles() -> list[FolderProfile]:
    target = data_directory() / "cross-platform-index-v1.json"
    try:
        profiles = (FolderProfile(**item) for item in json.loads(target.read_text(encoding="utf-8")))
        return [profile for profile in profiles if profile.folder.is_dir()]
    except (OSError, ValueError, TypeError, KeyError):
        return []


def _protected_anchor(folder_name: str) -> str | None:
    markers = ("提交", "申报", "申请", "参赛", "竞赛", "比赛", "award", "submission", "application")
    lowered = folder_name.casefold()
    if not any(marker in lowered for marker in markers): return None
    for marker in markers: lowered = lowered.replace(marker, " ")
    lowered = re.sub(r"\d{3,8}|[_\-\s]+", " ", lowered).strip()
    return lowered if len(lowered) >= 2 else None


def _intent_compatible(folder: Path, roots: set[Path], query: str) -> bool:
    # Inspect the actual ancestor chain. A parent with no sample files has no profile.
    for parent in chain((folder,), folder.parents):
        anchor = _protected_anchor(parent.name)
        if anchor and anchor not in query:
            return False
        if parent in roots:
            return True
    return False


def profiles_for_roots(roots: list[Path], cached: list[FolderProfile] | None = None) -> list[FolderProfile]:
    resolved_roots = [root.expanduser().resolve() for root in roots]
    uncovered = set(resolved_roots)
    scoped = {}
    for profile in cached if cached is not None else load_profiles():
        # Stored paths are canonical at index time. Revalidate the actual selected
        # destination below, so ordinary queries need no filesystem walk per profile.
        folder = profile.folder
        for root in resolved_roots:
            if folder.is_relative_to(root):
                scoped[profile.path] = profile
                uncovered.discard(root)
    if uncovered:
        scoped.update((p.path, p) for p in discover_profiles(r for r in resolved_roots if r in uncovered))
    return list(scoped.values())


def _document_category(query: str) -> str | None:
    # A pass must contain independently populated travel fields. A design
    # brief about boarding passes, or theatre seating alone, isn't a ticket.
    if "boarding pass" in query or "登机牌" in query:
        if any(term in query for term in ("template", "mockup", "sample boarding pass", "boarding pass example",
                                          "boarding pass sample", "demo boarding pass", "模板", "样张", "示例")):
            return None
        fields = (
            r"(?:\bgate\b|登机口)\s*[:：#-]?\s*[a-z]?\d{1,3}[a-z]?(?![a-z0-9])",
            r"(?:\bseat\b|座位号?)\s*[:：#-]?\s*\d{1,3}[a-z](?![a-z0-9])",
            r"(?:\bflight\b(?: no\.?)?|航班号?)\s*[:：#-]?\s*[a-z0-9]{2}\s?\d{1,4}(?![a-z0-9])",
            r"(?:\bboarding time\b|登机时间)\s*[:：-]?\s*\d{1,2}:\d{2}(?![a-z0-9])",
        )
        if sum(bool(re.search(field, query)) for field in fields) >= 2:
            return "旅行"

    review = ("code review", "source code audit", "pull request", "merge request", "代码审查", "代码评审", "合并请求")
    if any(signal in query for signal in review):
        if re.search(r"\b(?:building|postal|dress|zoning|fire|tax) code review\b", query):
            return None
        implementation = (
            "parser", "unit test", "return value", "exception handl", "null check", "syntax error", "async function",
            "test suite", "memory leak", "race condition", "stack trace", "error handling", "null pointer",
            "解析器", "单元测试", "返回值", "异常处理", "参数类型", "函数调用", "语法错误", "空指针", "内存泄漏", "错误处理",
        )
        if any(term in query for term in implementation) or ("parsing" in query and "syntax" in query):
            return "代码"
    return None


def recommend(path: Path, roots: list[Path], profiles: list[FolderProfile] | None = None) -> Suggestion:
    return recommend_from_content(path, roots, extract(path), profiles_for_roots(roots, profiles))


def recommend_from_content(
    path: Path, roots: list[Path], content: ExtractedContent, profile_list: list[FolderProfile]
) -> Suggestion:
    path = path.expanduser().resolve()
    resolved_roots = [root.expanduser().resolve() for root in roots]

    subject_match = classify_subject(path.stem, content.text)
    subject = subject_match[0] if subject_match else None
    confidence = subject_match[1] if subject_match else 0.0

    def suggestion_for(destination: Path, reason: str, confidence: float) -> Suggestion:
        resolved = destination.resolve()
        if destination != path.parent and not any(resolved.is_relative_to(root) for root in resolved_roots):
            destination = path.parent
            reason = "候选路径已超出所选归档目录，建议保留原位"
            confidence = 0.45
        proposed = suggest_filename(path, content, subject) or path.name
        return Suggestion(str(path), str(destination), proposed, reason, confidence, not destination.exists())

    intent = strong_content_intent(content)
    if intent:
        return suggestion_for(resolved_roots[0] / intent[0],
                              f"强内容用途识别为“{intent[0]}”，优先于普通目录相似度", intent[1])

    if _research_deliverable(path, content):
        destination = _research_destination(path, resolved_roots, profile_list)
        if destination:
            return Suggestion(str(path), str(destination), path.name, "研究交付件的项目名称与已有目录匹配", .91, False)
        return Suggestion(str(path), str(path.parent), path.name, "研究交付件缺少唯一匹配的项目目录，建议保留原位", .45, False)

    project_topic = specific_project_topic(path, content)
    if project_topic:
        return suggestion_for(resolved_roots[0] / project_topic,
                              f"文件名项目标识与正文主题共同指向“{project_topic}”", max(.92, confidence))

    root_set = set(resolved_roots)
    query = f"{content.text} {path.stem}".casefold()
    if subject:
        aliases = {subject.casefold(), *(alias.casefold() for alias in SUBJECTS[subject][0])}
        eligible = (
            folder for profile in profile_list
            if ((folder := profile.folder).name.casefold() in aliases
                or (subject == "地理" and _geography_course_name(folder.name)))
            and folder.is_dir() and _intent_compatible(folder.resolve(), root_set, query)
        )
        destination = (_geography_destination(eligible, resolved_roots, query)
                       if subject == "地理" else next(eligible, None))
        if destination:
            reason = f"层级学科识别为“学习 › {subject}”，并匹配已有目录"
        else:
            destination = resolved_roots[0] / subject
            reason = f"层级学科识别为“学习 › {subject}”"
    else:
        query_counter = Counter(tokens(f"{path.stem} {content.text[:10000]}"))
        query_vector = _vector(query_counter)
        minimum_score, minimum_margin = 0.20, 0.05
        scored: list[tuple[float, FolderProfile]] = []
        title_terms = set(tokens(path.stem))
        version_only = re.fullmatch(r"(?:final|draft|final version|draft version|终稿|定稿|最终版)(?: \d+)?", _project_label(path.stem))
        for profile in profile_list:
            if profile.sampled_files < 2 or profile.coherence < 0.18: continue
            # A version label supplies no identity. A lone term such as
            # "distribution" cannot connect such a document to a course.
            if version_only and len(query_counter.keys() & profile.weights.keys()) < 2:
                continue
            overlap = len(title_terms & profile.label_terms)
            if not overlap and profile.weights.keys().isdisjoint(query_vector):
                continue
            semantic = _cosine(query_vector, profile.weights)
            score = semantic * (0.72 + min(0.28, profile.coherence * 0.28)) + min(0.18, overlap * 0.09)
            # A weak runner-up still counts if it can invalidate the winning margin.
            if score >= minimum_score - minimum_margin:
                scored.append((score, profile))
        scored.sort(key=lambda item: item[0], reverse=True)
        # Only the two highest valid scores affect the decision. Check both the
        # indexed name and its current target before counting a finalist.
        finalists = []
        for score, profile in scored:
            folder = profile.folder
            if folder == path.parent or not _intent_compatible(folder, root_set, query):
                continue
            if folder.is_dir() and _intent_compatible(folder.resolve(), root_set, query):
                finalists.append((score, profile))
                if len(finalists) == 2:
                    break
        scored = finalists
        runner_up = scored[1][0] if len(scored) > 1 else 0
        if scored and scored[0][0] >= minimum_score and scored[0][0] - runner_up >= minimum_margin:
            destination = Path(scored[0][1].path)
            confidence = min(0.94, 0.56 + scored[0][0] * 0.8)
            reason = "对比式内容检索、目录一致度与用途门控一致指向该目录"
        else:
            category_scores = [(name, sum(term in query for term in terms)) for name, terms in GENERAL_CATEGORIES.items()]
            category_scores.sort(key=lambda item: item[1], reverse=True)
            if category_scores and category_scores[0][1] >= 2 and (len(category_scores) == 1 or category_scores[0][1] > category_scores[1][1]):
                destination = resolved_roots[0] / category_scores[0][0]
                confidence = 0.68
                reason = f"正文中多个独立证据指向“{category_scores[0][0]}”"
            elif category := _document_category(query.replace("_", " ").replace("-", " ")):
                destination = resolved_roots[0] / category
                confidence = 0.68
                reason = ("识别到登机牌及多项已填写的出行信息" if category == "旅行" else
                          "识别到代码评审用途和具体实现细节")
            else:
                destination = path.parent
                confidence = 0.45
                reason = "证据不足或候选太接近，建议保留原位"
    return suggestion_for(destination, reason, confidence)


def collision_safe_destination(folder: Path, name: str) -> Path:
    candidate = folder / name
    index = 2
    while candidate.exists():
        candidate = folder / f"{Path(name).stem} {index}{Path(name).suffix}"
        index += 1
    return candidate


def plan_move(suggestion: Suggestion, destination: Path | None = None, file_name: str | None = None,
              expected_action: str | None = None) -> tuple[Path, Path]:
    """Resolve the requested name and directory and verify the confirmed operation without writing."""
    source = Path(suggestion.source).resolve()
    folder = (destination or Path(suggestion.destination)).expanduser().resolve()
    name = Path(file_name or suggestion.proposed_file_name).name
    if source.suffix and Path(name).suffix.casefold() != source.suffix.casefold():
        name = f"{Path(name).stem}{source.suffix}"
    requested = folder / name
    if expected_action:
        move = source.parent != requested.parent
        rename = os.path.normcase(source.name) != os.path.normcase(requested.name)
        action, label = {
            (False, False): ("keep", "保留原位和原名"), (False, True): ("rename", "在原目录改名"),
            (True, False): ("move", "移动"), (True, True): ("move-and-rename", "移动并改名"),
        }[move, rename]
        if expected_action != "organize" and action != expected_action:
            raise ValueError(f"文件仍在原位。实际操作为「{label}」，目标为「{requested}」。请核对并编辑目标文件夹或文件名后再确认。")
    return source, requested


def confirm_move(suggestion: Suggestion, destination: Path | None = None, file_name: str | None = None,
                 expected_action: str | None = None) -> Path:
    source, requested = plan_move(suggestion, destination, file_name, expected_action)
    if requested == source:
        return source
    requested.parent.mkdir(parents=True, exist_ok=True)
    target = collision_safe_destination(requested.parent, requested.name)
    return Path(shutil.move(str(source), str(target)))
