import Foundation

public enum CurrencyFormatter {
    private static let lock = NSLock()
    private static var _eurToUsd: Double = 1.08
    private static var _eurToGbp: Double = 0.85

    public static let supportedCurrencies: [String] = [
        "EUR", "USD", "GBP", "CAD", "AUD", "PLN", "SEK", "JPY"
    ]

    public static func updateLiveRates(eurToUsd: Double, eurToGbp: Double) {
        lock.lock()
        defer { lock.unlock() }
        if eurToUsd > 0.5 && eurToUsd < 2.5 {
            _eurToUsd = eurToUsd
        }
        if eurToGbp > 0.4 && eurToGbp < 2.0 {
            _eurToGbp = eurToGbp
        }
    }

    private static func currentRates() -> (eurToUsd: Double, eurToGbp: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (_eurToUsd, _eurToGbp)
    }

    private static let formatterLock = NSLock()

    private static let usdFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "en_US")
        f.currencyCode = "USD"
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static let gbpFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "en_GB")
        f.currencyCode = "GBP"
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static let eurFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "de_DE")
        f.currencyCode = "EUR"
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static let jpyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    private static let plainDecimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static func normalizeCode(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "EUR" }
        // Fast path for already-normalized 3-letter uppercase codes
        if raw.count == 3 {
            switch raw {
            case "EUR", "USD", "GBP", "CAD", "AUD", "PLN", "SEK", "JPY":
                return raw
            default:
                break
            }
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "EUR" : trimmed.uppercased()
    }

    public static func formatCents(_ cents: Int?, currency: String? = "EUR") -> String {
        guard let cents else { return "—" }
        let amount = Double(cents) / 100.0
        let code = normalizeCode(currency)

        switch code {
        case "USD":
            formatterLock.lock()
            let formatted = usdFormatter.string(from: NSNumber(value: amount))
            formatterLock.unlock()
            return formatted ?? String(format: "$%.2f", amount)
        case "GBP":
            formatterLock.lock()
            let formatted = gbpFormatter.string(from: NSNumber(value: amount))
            formatterLock.unlock()
            return formatted ?? String(format: "£%.2f", amount)
        case "CAD":
            return String(format: "CA$%.2f", amount)
        case "AUD":
            return String(format: "A$%.2f", amount)
        case "PLN":
            return formatPlain(amount, suffix: " zł")
        case "SEK":
            return formatPlain(amount, suffix: " kr")
        case "JPY":
            let rounded = Int(amount.rounded())
            formatterLock.lock()
            let formatted = jpyFormatter.string(from: NSNumber(value: rounded))
            formatterLock.unlock()
            return "¥" + (formatted ?? "\(rounded)")
        default:
            formatterLock.lock()
            let formatted = eurFormatter.string(from: NSNumber(value: amount))
            formatterLock.unlock()
            return formatted ?? String(format: "%.2f €", amount)
        }
    }

    private static func formatPlain(_ amount: Double, suffix: String) -> String {
        formatterLock.lock()
        let formatted = plainDecimalFormatter.string(from: NSNumber(value: amount))
        formatterLock.unlock()
        return (formatted ?? String(format: "%.2f", amount)) + suffix
    }

    private static func toApproxEurCents(_ cents: Int, normalizedCode code: String, rates: (eurToUsd: Double, eurToGbp: Double)) -> Int {
        let factor: Double
        switch code {
        case "USD": factor = 1.0 / rates.eurToUsd
        case "GBP": factor = 1.0 / rates.eurToGbp
        case "CAD": factor = 0.68
        case "AUD": factor = 0.61
        case "PLN": factor = 0.23
        case "SEK": factor = 0.088
        case "JPY": factor = 0.0062
        default: factor = 1.0
        }
        return Int((Double(cents) * factor).rounded())
    }

    public static func toApproxEurCents(_ cents: Int, currency: String?) -> Int {
        let rates = currentRates()
        return toApproxEurCents(cents, normalizedCode: normalizeCode(currency), rates: rates)
    }

    public static func convertCents(_ cents: Int, from fromCurrency: String?, to toCurrency: String?) -> Int {
        let from = normalizeCode(fromCurrency)
        let to = normalizeCode(toCurrency)
        if from == to { return cents }

        let rates = currentRates()
        let eurCents = toApproxEurCents(cents, normalizedCode: from, rates: rates)
        switch to {
        case "USD": return Int((Double(eurCents) * rates.eurToUsd).rounded())
        case "GBP": return Int((Double(eurCents) * rates.eurToGbp).rounded())
        case "CAD": return Int((Double(eurCents) / 0.68).rounded())
        case "AUD": return Int((Double(eurCents) / 0.61).rounded())
        case "PLN": return Int((Double(eurCents) / 0.23).rounded())
        case "SEK": return Int((Double(eurCents) / 0.088).rounded())
        case "JPY": return Int((Double(eurCents) / 0.0062).rounded())
        default: return eurCents
        }
    }
}
