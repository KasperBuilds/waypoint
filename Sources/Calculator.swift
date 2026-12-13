import Foundation

enum Calculator {
    enum Result: Equatable {
        case answer(String)
        case incomplete
        case error(String)
    }

    static func evaluate(_ query: String) -> Result? {
        let operators = "+-−*×/÷^"
        guard query.utf8.count <= 256, !query.hasPrefix("/"),
              query.contains(where: operators.contains),
              query.allSatisfy({ $0.isWhitespace || "0123456789.()".contains($0) || operators.contains($0) })
        else { return nil }

        let expression = query.replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
        var parser = Parser(input: expression[...])
        do {
            let value = try parser.sum()
            guard parser.remainingIsBlank else { return .incomplete }
            guard value.isFinite else { return .error("Result is outside the calculator’s range") }
            let display = String(format: "%.15g", locale: Locale(identifier: "en_US_POSIX"), value == 0 ? 0.0 : value)
            return .answer(display)
        } catch ParseError.divisionByZero {
            return .error("Cannot divide by zero")
        } catch {
            return .incomplete
        }
    }

    private enum ParseError: Swift.Error {
        case syntax, divisionByZero
    }

    private struct Parser {
        var input: Substring

        var remainingIsBlank: Bool { input.allSatisfy(\.isWhitespace) }

        mutating func sum() throws -> Double {
            var value = try product()
            while true {
                if consume("+") { value += try product() }
                else if consume("-") { value -= try product() }
                else { return value }
            }
        }

        private mutating func product() throws -> Double {
            var value = try signed()
            while true {
                if consume("*") { value *= try signed() }
                else if consume("/") {
                    let divisor = try signed()
                    guard divisor != 0 else { throw ParseError.divisionByZero }
                    value /= divisor
                } else { return value }
            }
        }

        private mutating func signed() throws -> Double {
            if consume("+") { return try signed() }
            if consume("-") { return -(try signed()) }
            let base = try atom()
            if consume("^") { return pow(base, try signed()) }
            return base
        }

        private mutating func atom() throws -> Double {
            if consume("(") {
                let value = try sum()
                guard consume(")") else { throw ParseError.syntax }
                return value
            }
            let digits = input.prefix { "0123456789.".contains($0) }
            guard let value = Double(digits) else { throw ParseError.syntax }
            input.removeFirst(digits.count)
            return value
        }

        private mutating func consume(_ character: Character) -> Bool {
            while input.first?.isWhitespace == true { input.removeFirst() }
            guard input.first == character else { return false }
            input.removeFirst()
            return true
        }
    }
}
