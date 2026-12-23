import Foundation

public enum Version {
    /// Сравнивает версии по сегментам, разделённым точкой.
    /// Числовые сегменты сравниваются как числа, остальные — лексикографически;
    /// отсутствующие сегменты считаются нулём.
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let left = a.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let right = b.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let l = index < left.count ? left[index] : "0"
            let r = index < right.count ? right[index] : "0"
            if let ln = Int(l), let rn = Int(r) {
                if ln < rn { return .orderedAscending }
                if ln > rn { return .orderedDescending }
            } else if l != r {
                return l < r ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }
}
