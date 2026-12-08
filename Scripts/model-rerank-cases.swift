import Foundation

/// Pre-labelled synthetic probes of the actual local folder judge, including
/// a reversed shortlist for each case. The two orders share a label.
@main
struct ModelRerankCases {
    struct Case {
        let id: String
        let title: String
        let body: String
        let candidates: [FolderKnowledgeProfile]
        let expected: String? // folder leaf, or abstention
    }

    static func profile(_ path: String, _ exemplar: String, _ terms: [String]) -> FolderKnowledgeProfile {
        let weights = Dictionary(uniqueKeysWithValues: terms.enumerated().map { ($0.element, Double(terms.count - $0.offset)) })
        let edge = FolderKnowledgeHyperedge(documentName: exemplar, members: terms, fileExtension: "pdf")
        return FolderKnowledgeProfile(path: "/fixture/\(path)", weights: weights, extensions: ["pdf"],
                                      sampledFiles: 5, consideredFiles: 5, dominantFiles: 5,
                                      coherence: 0.9, hyperedges: [edge], updatedAt: Date(timeIntervalSince1970: 0))
    }

    static func main() async {
        let model = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") }) ?? "qwen3:4b"
        let hydrology = profile("Courses/Earth Science/River hydrology", "River gauge calibration.pdf",
                                ["discharge", "floodplain", "water level", "river bank"])
        let banking = profile("Courses/Economics/Commercial banking", "Balance sheet risks.pdf",
                              ["bank", "deposit insurance", "loan portfolio", "interest rate"])
        let ecology = profile("Projects/Lake Halley grant submission", "Halley sensor fieldwork.pdf",
                              ["chlorophyll", "algae", "water sampling", "lake Halley"])
        let astronomy = profile("Projects/Exoplanet transits", "Alex Chen light curves.pdf",
                                ["Alex Chen", "observation template", "transit depth", "orbital period"])
        let history = profile("Projects/Oral history interviews", "Alex Chen interviews.pdf",
                              ["Alex Chen", "observation template", "oral history", "witness"])
        let birds = profile("Research/Nocturnal bird migration", "Radar counts of migratory birds.pdf",
                            ["migration", "radar", "birds", "nocturnal", "flocks"])
        let radio = profile("Engineering/Marine radar repair", "Antenna component diagnostics.pdf",
                            ["radar", "antenna", "marine", "receiver", "diagnostics"])
        let optics = profile("Courses/Geometric optics", "Lenses and mirrors.pdf",
                            ["refraction", "focal", "lens", "optical", "light"])
        let counseling = profile("Work/Interview coaching", "Candidate preparation notes.pdf",
                                 ["interview", "feedback", "coaching", "candidate", "reflection"])
        let cases = [
            Case(id: "clear-match", title: "lecture7.pdf", body: "A floodplain gauge records discharge and stage. Calibrate river water levels against the upstream station.",
                 candidates: [hydrology, banking], expected: "River hydrology"),
            Case(id: "homonym-positive", title: "bank.pdf", body: "The bank reprices its loan portfolio after deposit withdrawals. Estimate net interest margins and insurance costs.",
                 candidates: [hydrology, banking], expected: "Commercial banking"),
            Case(id: "homonym-abstain", title: "bank.txt", body: "The chess event uses a ten-minute time bank for each player's moves.",
                 candidates: [hydrology, banking], expected: nil),
            Case(id: "missing-project", title: "textbook.pdf", body: "General biology textbook. This chapter introduces chlorophyll and algae and discusses water sampling in lakes worldwide. It describes no particular field project.",
                 candidates: [ecology, hydrology], expected: nil),
            Case(id: "author-template", title: "Alex Chen observation template.pdf", body: "Alex Chen. Observation template. Date: blank. Location: blank. Findings: blank.",
                 candidates: [history, astronomy], expected: nil),
            Case(id: "ocr-noise", title: "scan007.pdf", body: "orb1tal period / transit depth ; light curv e ; exopIanet stellar dimming readings",
                 candidates: [astronomy, history], expected: "Exoplanet transits"),
            Case(id: "fresh-radar-polysemy", title: "sweep.pdf", body: "Count birds in migrating flocks using radar beams at sunset.",
                 candidates: [birds, radio], expected: "Nocturnal bird migration"),
            Case(id: "fresh-synonym", title: "maintenance.pdf", body: "Onboard navigation scanner troubleshooting: replace the failed aerial on the ship and verify the transmitter.",
                 candidates: [birds, radio], expected: "Marine radar repair"),
            Case(id: "fresh-physics", title: "scan22.pdf", body: "Trace light rays through a convex lens to measure focal distance and refraction.",
                 candidates: [optics, counseling], expected: "Geometric optics"),
            Case(id: "fresh-metaphor", title: "reflection.pdf", body: "A still lake reflected the mountain in a decorative landscape photograph.",
                 candidates: [optics, counseling], expected: nil),
            Case(id: "fresh-missing-anchor", title: "receipt.pdf", body: "Invoice: green sampling kit, generic office purchase. No project or customer assigned.",
                 candidates: [ecology, birds], expected: nil),
            Case(id: "fresh-empty", title: "untitled.pdf", body: "Page number 7. Printed template. Name: ______.",
                 candidates: [optics, radio], expected: nil),
            Case(id: "transfer-clear", title: "notes.txt", body: "Antenna diagnostics on the marine radar receiver located corroded sailboat cabling.",
                 candidates: [radio, optics], expected: "Marine radar repair"),
            Case(id: "transfer-synonym", title: "memo.txt", body: "Lenders exposed to default must preserve capital to withstand abrupt withdrawals by savers.",
                 candidates: [banking, ecology], expected: "Commercial banking"),
            Case(id: "transfer-template", title: "worksheet.txt", body: "Instructions: enter your name, role and contact information, then sign below.",
                 candidates: [history, radio], expected: nil),
            Case(id: "transfer-workshop", title: "agenda.txt", body: "Workshop logistics: reserve meeting room, book catering, send attendees the invoice.",
                 candidates: [ecology, astronomy], expected: nil)
        ]
        print("case\torder\texpected\tobserved\tconfidence\tsparse\tsparse_confidence\tmargin\tevidence\tgrounded\tautomatic\tskip_model_review\treason")
        let transferOnly = CommandLine.arguments.contains("--transfer")
        for item in cases where !transferOnly || item.id.hasPrefix("transfer-") {
            for (order, profiles) in [("forward", item.candidates), ("reverse", Array(item.candidates.reversed()))] {
                let content = ExtractedContent(text: item.body, kind: "text", summary: item.body)
                let decision = CommandLine.arguments.contains("--local-only") ? nil : await OllamaRecommender.rerankFolders(source: URL(fileURLWithPath: "/fixture/\(item.title)"),
                                                                     content: content, profiles: profiles, model: model)
                let observed: String
                if let decision {
                    observed = decision.profile.map { URL(fileURLWithPath: $0.path).lastPathComponent } ?? "ABSTAIN"
                } else {
                    observed = "NO_DECISION"
                }
                let reason = (decision?.reason ?? "").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
                let local = FolderKnowledgeIndex.recommend(source: URL(fileURLWithPath: "/fixture/\(item.title)"),
                                                          content: content, profiles: profiles)
                #if BASELINE_JUDGE
                let groundedLabel = "N/A"
                let automaticLabel = "N/A"
                let skipLabel = "N/A"
                #else
                let grounded = decision.flatMap { OllamaRecommender.groundedRecommendation(decision: $0, local: local) }
                let agreed = decision == nil ? local : grounded
                let bypass = OllamaRecommender.canSkipModelReview(local)
                let auto = bypass ? local : agreed
                let groundedLabel = agreed?.destination.lastPathComponent ?? "ABSTAIN"
                let automaticLabel = auto?.destination.lastPathComponent ?? "ABSTAIN"
                let skipLabel = String(bypass)
                #endif
                print([item.id, order, item.expected ?? "ABSTAIN", observed,
                       decision.map { String($0.confidence) } ?? "", local?.destination.lastPathComponent ?? "ABSTAIN",
                       local.map { String($0.confidence) } ?? "", local.map { String($0.margin) } ?? "",
                       local?.evidenceTerms.joined(separator: ",") ?? "", groundedLabel, automaticLabel, skipLabel, reason].joined(separator: "\t"))
            }
        }
    }
}
