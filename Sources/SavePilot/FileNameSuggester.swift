import Foundation

struct FileNameRecommendation: Sendable {
    let fileName: String
    let reason: String
    let confidence: Double
}

enum FileNameSuggester {
    static func suggest(
        source: URL,
        content: ExtractedContent,
        academic: AcademicSubjectMatch?,
        preferredSeparator: String = "_"
    ) -> FileNameRecommendation? {
        let originalBase = source.deletingPathExtension().lastPathComponent
        guard isLowInformation(originalBase) else { return nil }

        let body = String((content.text.isEmpty ? content.summary : content.text).prefix(4_000))
        let english = usesEnglish(body, detected: content.metadata["语言"])
        let evidence = body.lowercased()
        let separator = ["_", "-", " - ", " "].contains(preferredSeparator) ? preferredSeparator : "_"

        func recommendation(_ parts: [String], reason: String, confidence: Double) -> FileNameRecommendation? {
            let base = sanitize(parts.joined(separator: separator))
            let ext = source.pathExtension
            let name = ext.isEmpty ? base : "\(base).\(ext)"
            guard !base.isEmpty, name.caseInsensitiveCompare(source.lastPathComponent) != .orderedSame else { return nil }
            return FileNameRecommendation(fileName: name, reason: reason, confidence: confidence)
        }

        if content.signals.contains("敏感凭证值已隐藏") {
            // JSON credential exports have machine keys but no natural-language naming preference.
            let hasProse = !evidence.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
            let label = english && hasProse ? "Sensitive Credentials_Do Not Share" : "敏感账号凭证_请勿分享"
            return recommendation([label], reason: "正文含敏感凭证，已使用通用文件名", confidence: 0.99)
        }
        let dateParts = normalizedDate(in: evidence).map { [$0] } ?? []
        if isSeminar(evidence) {
            return recommendation([english ? "Seminar" : "研讨会"] + dateParts,
                                  reason: "正文开头和活动信息表明这是研讨会材料", confidence: 0.86)
        }
        guard let academic else {
            guard let (title, strength) = documentType(in: evidence, english: english) else { return nil }
            return recommendation([title] + dateParts, reason: "根据正文中的文档类型和日期命名", confidence: strength)
        }
        let englishSubjects = ["物理": "Physics", "数学": "Mathematics", "统计": "Statistics", "经济学": "Economics",
                               "计算机": "Computer Science", "化学": "Chemistry", "生物": "Biology",
                               "地理": "Geography", "历史": "History", "语言": "Language"]
        var parts = [english ? (englishSubjects[academic.folderName] ?? academic.folderName) : academic.folderName]
        if academic.folderName == "物理" {
            if evidence.contains("ap physics c") || evidence.contains("ap物理c") {
                parts[0] = english ? "AP Physics C" : "AP物理C"
            }
            if evidence.contains("mechanics") || evidence.contains("mech-") || evidence.contains("力学") {
                parts.append(english ? "Mechanics" : "力学")
            } else if evidence.contains("electric") || evidence.contains("gauss") || evidence.contains("电磁") {
                parts.append(english ? "Electromagnetism" : "电磁学")
            }
        }
        if let number = homeworkNumber(in: "\(originalBase) \(evidence)") {
            parts.append(english ? "Homework \(number)" : "作业\(number)")
        } else if evidence.contains("homework") || evidence.contains("作业") {
            parts.append(english ? "Homework" : "作业")
        } else if evidence.contains("textbook") || evidence.contains("chapter") || evidence.contains("教材") {
            parts.append(english ? "Textbook" : "教材")
        } else if evidence.contains("lecture") || evidence.contains("讲义") {
            parts.append(english ? "Lecture Notes" : "讲义")
        } else {
            parts.append(english ? "Study Materials" : "学习资料")
        }
        return recommendation(parts, reason: "根据正文中的学科、课程和资料类型命名",
                              confidence: min(0.96, academic.confidence + 0.04))
    }

    private static func usesEnglish(_ body: String, detected: String?) -> Bool {
        if detected == "en" { return true }
        if detected?.hasPrefix("zh") == true { return false }
        // Short headings often have no language tag. Count whole English words against Han characters.
        let han = body.unicodeScalars.filter { (0x3400...0x9FFF).contains($0.value) }.count
        let words = body.split { !$0.isASCII || !$0.isLetter }
        return !words.isEmpty && words.count > han / 2
    }

    private static func isSeminar(_ evidence: String) -> Bool {
        let heading = String(evidence.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
        let seminar = #"\bseminar\b|研讨会|研討會"#
        guard heading.range(of: seminar, options: .regularExpression) != nil else { return false }
        // Stop at the first sentence so a reference in a lecture or a line item on a receipt is excluded.
        let title = String(heading.prefix { !".!?。！？\n".contains($0) })
        guard title.range(of: seminar, options: .regularExpression) != nil else { return false }
        let otherPurpose = #"\b(?:receipt|invoice|paid|worksheet|lecture notes|homework|textbook|exam|meeting minutes|attended|attend|see|cites?|cited|discussed|considering)\b|收据|收據|发票|講義|讲义|作业|会议纪要|會議紀要|会议记录|讨论|引用|参加了|参加过"#
        guard title.range(of: otherPurpose, options: .regularExpression) == nil else { return false }
        let explicit = #"^(?:research |departmental |academic |weekly )?seminar(?:$|\s+(?:on|in|programme|program|announcement|invitation|agenda)\b|\s*[:：])|^(?:学术|學術|专题|專題)?研[讨討][会會](?:$|通知|邀请|議程|议程|[:：])"#
        if title.range(of: explicit, options: .regularExpression) != nil { return true }
        let namedEvent = #"^(?:[a-z-]+ ){1,5}seminar(?:$|\s*[:：–—-]|\s+(?:on|in|series|agenda|speaker|presenter|venue|program|programme)\b)|^[\p{Han}]{1,14}研[讨討][会會](?:$|通知|邀请|邀請|议程|議程|[:：]|\s+(?:主讲|主講|议程|議程|会场|會場|嘉宾|嘉賓))"#
        guard title.range(of: namedEvent, options: .regularExpression) != nil else { return false }
        return ["speaker", "venue", "keynote", "presenter", "agenda", "主讲", "主講", "主办", "議程", "议程", "会场"].contains {
            evidence.contains($0)
        }
    }

    private static func documentType(in evidence: String, english: Bool) -> (String, Double)? {
        let descriptors: [(zh: String, en: String, signals: [String], minimum: Int)] = [
            ("发票", "Invoice", ["invoice", "invoice number", "amount due", "tax", "发票", "税额", "价税合计"], 2),
            ("收据", "Receipt", ["receipt", "paid", "total", "purchase", "收据", "已付", "小票"], 2),
            ("会议记录", "Meeting Minutes", ["meeting minutes", "attendees", "agenda", "action items", "会议纪要", "参会人", "待办"], 2),
            ("面试记录", "Interview Notes", ["interview", "candidate", "hiring", "resume", "面试", "候选人", "简历"], 2),
            ("合同", "Contract", ["agreement", "contract", "parties", "signature", "terms", "合同", "协议", "签署"], 3),
            ("行程单", "Itinerary", ["itinerary", "flight", "hotel", "booking", "行程", "航班", "酒店", "预订"], 3),
            ("医疗报告", "Medical Report", ["diagnosis", "patient", "hospital", "prescription", "诊断", "患者", "医院", "处方"], 3)
        ]
        let ranked = descriptors.map { descriptor in
            (descriptor, descriptor.signals.filter { evidence.contains($0) }.count)
        }.sorted { $0.1 > $1.1 }
        guard let best = ranked.first, best.1 >= best.0.minimum,
              best.1 > (ranked.dropFirst().first?.1 ?? 0)
        else { return nil }
        return (english ? best.0.en : best.0.zh, min(0.92, 0.70 + Double(best.1) * 0.055))
    }

    private static func normalizedDate(in evidence: String) -> String? {
        let patterns = [
            #"\b(20\d{2})[\-\/.](\d{1,2})[\-\/.](\d{1,2})\b"#,
            #"(20\d{2})年(\d{1,2})月(\d{1,2})日"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(
                    in: evidence,
                    range: NSRange(evidence.startIndex..<evidence.endIndex, in: evidence)
                  ), match.numberOfRanges == 4,
                  let yearRange = Range(match.range(at: 1), in: evidence),
                  let monthRange = Range(match.range(at: 2), in: evidence),
                  let dayRange = Range(match.range(at: 3), in: evidence),
                  let month = Int(evidence[monthRange]),
                  let day = Int(evidence[dayRange])
            else { continue }
            return String(format: "%@-%02d-%02d", String(evidence[yearRange]), month, day)
        }
        return nil
    }

    private static func isLowInformation(_ base: String) -> Bool {
        let normalized = base.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.range(of: #"^(hw|homework|assignment)[ _-]*\d{0,3}$"#, options: .regularExpression) != nil { return true }
        if normalized.range(of: #"^(untitled|document|doc|scan|scanned|image|img|download|file)[ _-]*\d{0,6}$"#, options: .regularExpression) != nil { return true }
        if normalized.range(of: #"^(?:未命名|无标题|無標題|文档|文檔|扫描件?|掃描件?|图片|圖片|文件|下载|下載)[ _-]*\d{0,6}$"#, options: .regularExpression) != nil { return true }
        return !normalized.isEmpty && normalized.allSatisfy(\.isNumber)
    }

    private static func homeworkNumber(in evidence: String) -> String? {
        let patterns = [#"\bhw[ _-]*(\d{1,3})\b"#, #"homework[ #_-]*(\d{1,3})\b"#, #"作业[ _-]*(\d{1,3})"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(evidence.startIndex..<evidence.endIndex, in: evidence)
            guard let match = regex.firstMatch(in: evidence, range: range), match.numberOfRanges > 1,
                  let numberRange = Range(match.range(at: 1), in: evidence)
            else { continue }
            return String(evidence[numberRange])
        }
        return nil
    }

    private static func sanitize(_ value: String) -> String {
        String(value
            .replacingOccurrences(of: #"[/:\\\x00-\x1F]"#, with: "_", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            .prefix(90))
    }
}
