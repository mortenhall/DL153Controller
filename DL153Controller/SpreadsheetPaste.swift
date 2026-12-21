import Foundation

/// Parses text copied from a spreadsheet: one row per channel, optional second column with a color name.
enum SpreadsheetPaste {
    struct Row: Equatable {
        var name: String?
        var color: ChannelColor?
    }

    static func parse(_ text: String, limit: Int) -> [Row] {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines.prefix(limit).map { line in
            let cells = line.components(separatedBy: "\t")
            let name = cells[0].trimmingCharacters(in: .whitespaces)
            let color = cells.dropFirst().first.flatMap {
                ChannelColor(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased())
            }
            return Row(name: name.isEmpty ? nil : name, color: color)
        }
    }
}
