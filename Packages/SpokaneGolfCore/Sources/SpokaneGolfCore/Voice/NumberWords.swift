import Foundation

/// Turns spoken number words into digits: "one sixty five" -> 165, "a hundred sixty-five" -> 165, "twelve" -> 12.
enum NumberWords {
    private static let ones: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    ]
    private static let teens: [String: Int] = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let ordinals: [String: String] = [
        "first": "one", "second": "two", "third": "three", "fourth": "four", "fifth": "five", "sixth": "six",
        "seventh": "seven", "eighth": "eight", "ninth": "nine",
    ]

    /// Value of a single small number word or digit string ("seven", "7", "sixth"), nil otherwise.
    static func smallValue(_ word: String) -> Int? {
        if let n = Int(word), n >= 0, n <= 999 { return n }
        if let v = ones[word] { return v }
        if let o = ordinals[word], let v = ones[o] { return v }
        return nil
    }

    static func isNumberWord(_ word: String) -> Bool {
        if Int(word) != nil { return word.count <= 4 }
        return ones[word] != nil || teens[word] != nil || tens[word] != nil || word == "hundred"
    }

    /// Replaces ordinals ("sixth") with their cardinal ("six") so "sixth iron" reads like "six iron".
    static func cardinal(forOrdinal word: String) -> String? { ordinals[word] }

    /// Converts a run of number words and digit strings (no commas inside) into one or more numbers.
    static func values(in run: [String]) -> [Int] {
        var result: [Int] = []
        var index = 0
        while index < run.count {
            let (value, used) = parse(run, at: index)
            result.append(value)
            index += max(used, 1)
        }
        return result
    }

    private static func under100(_ run: [String], at i: Int) -> (Int, Int)? {
        guard i < run.count else { return nil }
        let word = run[i]
        if let n = Int(word), n < 100 { return (n, 1) }
        if let v = teens[word] { return (v, 1) }
        if let t = tens[word] {
            if i + 1 < run.count, let o = ones[run[i + 1]], o > 0 { return (t + o, 2) }
            if i + 1 < run.count, let o = Int(run[i + 1]), (1...9).contains(o) { return (t + o, 2) }
            return (t, 1)
        }
        if let v = ones[word] { return (v, 1) }
        return nil
    }

    private static func parse(_ run: [String], at i: Int) -> (Int, Int) {
        var start = i
        if run[start] == "a", start + 1 < run.count, run[start + 1] == "hundred" { start += 1 }
        let word = run[start]
        if let n = Int(word) { return (n, start - i + 1) }
        if word == "hundred" {
            let rest = under100(run, at: start + 1)
            return (100 + (rest?.0 ?? 0), start - i + 1 + (rest?.1 ?? 0))
        }
        if let digit = ones[word], digit > 0 {
            if start + 1 < run.count, run[start + 1] == "hundred" {
                let rest = under100(run, at: start + 2)
                return (digit * 100 + (rest?.0 ?? 0), start - i + 2 + (rest?.1 ?? 0))
            }
            // "one sixty five", "two forty": a digit followed by a teen or tens word.
            if start + 1 < run.count, teens[run[start + 1]] != nil || tens[run[start + 1]] != nil,
               let rest = under100(run, at: start + 1) {
                return (digit * 100 + rest.0, start - i + 1 + rest.1)
            }
            // "one six five": up to three single digits spoken one by one.
            var digits = [digit]
            var j = start + 1
            while j < run.count, digits.count < 3, let next = ones[run[j]] {
                digits.append(next)
                j += 1
            }
            if digits.count >= 2 {
                return (digits.reduce(0) { $0 * 10 + $1 }, j - i)
            }
            return (digit, start - i + 1)
        }
        if let rest = under100(run, at: start) { return (rest.0, start - i + rest.1) }
        return (0, 1)
    }
}
