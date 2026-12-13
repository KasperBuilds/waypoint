import Foundation

struct CurrencyConversion {
    enum Currency: String, CaseIterable {
        case sgd = "SGD", eur = "EUR", usd = "USD"

        var flag: String {
            switch self {
            case .sgd: "🇸🇬"
            case .eur: "🇪🇺"
            case .usd: "🇺🇸"
            }
        }
    }

    let amount: Decimal
    let source: Currency

    init?(_ query: String) {
        let parts = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard parts.count == 2 else { return nil }
        switch parts[1] {
        case "usd": source = .usd
        case "sgd": source = .sgd
        case "eur", "euro", "euros": source = .eur
        default: return nil
        }
        let number = String(parts[0])
        guard number.wholeMatch(of: #/[+-]?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?/#) != nil,
              let value = Decimal(string: number.replacingOccurrences(of: ",", with: "")) else { return nil }
        amount = value
    }

    struct Rates {
        let fetched = Date()
        let perDollar: [Currency: Decimal]

        static func fetch() async throws -> Rates {
            struct Response: Decodable {
                struct Payload: Decodable {
                    let currency: String
                    let rates: [String: String]
                }
                let data: Payload
            }
            let url = URL(string: "https://api.coinbase.com/v2/exchange-rates?currency=USD")!
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let payload = try JSONDecoder().decode(Response.self, from: data).data
            guard payload.currency == "USD",
                  let sgd = Decimal(string: payload.rates["SGD"] ?? ""), sgd > 0,
                  let eur = Decimal(string: payload.rates["EUR"] ?? ""), eur > 0 else {
                throw URLError(.cannotParseResponse)
            }
            return Rates(perDollar: [.usd: 1, .sgd: sgd, .eur: eur])
        }
    }

    func results(using rates: Rates) -> [(currency: Currency, value: String)] {
        guard let base = rates.perDollar[source] else { return [] }
        return Currency.allCases.compactMap { target in
            guard target != source, let rate = rates.perDollar[target] else { return nil }
            let converted = amount * rate / base
            let value = converted.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(2)))
            return (target, value)
        }
    }
}
