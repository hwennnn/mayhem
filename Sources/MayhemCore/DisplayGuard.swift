import Foundation

public enum DisplayGuard {
    public static func violations(in text: String) -> [String] {
        violations(in: text, checks: shared + offerOnly)
    }

    public static func violations(inRerollTip text: String) -> [String] {
        violations(in: text, checks: shared)
    }

    private struct Check {
        let label: String
        let regex: NSRegularExpression

        init(_ label: String, _ pattern: String) {
            self.label = label
            self.regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        }
    }

    private static let outcome = "(?:win|wins|won|winning|pick|picks|picked|ban|bans|banned|play|played)"

    private static let shared: [Check] = [
        Check("rate wording", #"\b(?:win|pick|ban|play)[\s-]*rates?\b"#),
        Check("rate wording", #"\b(?:wr|pickrate|winrate|banrate)\b"#),
        Check("percentage tied to win or pick", #"\d\s*(?:%|percent)[^.!?]{0,40}\b"# + outcome + #"\b"#),
        Check("percentage tied to win or pick", #"\b"# + outcome + #"\b[^.!?]{0,40}\d\s*(?:%|percent)"#),
        Check("tier wording", #"\b[sabcdf][+-]?[\s-]tier\b"#),
        Check("tier wording", #"\btier[\s-]*(?:\d|[sabcdf]\b|lists?\b)"#),
        Check("tier wording", #"\b(?:top|god|high|mid|low|bottom)[\s-]tier\b"#),
        Check("tier wording", #"\b(?:op|overpowered|underpowered|meta)\b"#),
        Check("ranking wording", #"\b(?:best|worst|strongest|weakest)\b"#),
        Check("ranking wording", #"\b(?:better|worse|stronger|weaker) than\b"#),
        Check("ranking wording", #"#\s*1\b"#),
        Check("ranking wording", #"\b(?:number one|top pick|top choice)\b"#),
        Check("choice wording", #"\b(?:pick|take|skip|keep|avoid|choose|grab) this\b"#),
        Check("choice wording", #"\bmust[\s-](?:pick|take|have)\b"#),
        Check("choice wording", #"\b(?:always|never) (?:take|pick|skip|keep|choose)\b"#),
        Check("choice wording", #"\brecommend(?:ed|s|ation|ations)?\b"#),
    ]

    private static let offerOnly: [Check] = [
        Check("choice wording", #"\b(?:re-?roll|refresh)(?:s|es|ed|ing)?\b"#),
    ]

    private static func violations(in text: String, checks: [Check]) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        var found: [String] = []
        for check in checks {
            for match in check.regex.matches(in: text, range: range) {
                let hit = "\(check.label): \"\((text as NSString).substring(with: match.range))\""
                if !found.contains(hit) {
                    found.append(hit)
                }
            }
        }
        return found
    }
}
