import Foundation
import NotchbanCore

/// `notchban --progress [repo] [--html out.html --template page.html]`: the repository's progress report, the same one
/// the app shows. Prints the JSON, or with `--html` fills the template's `/*DATA*/null` and writes one page.
/// Warnings go to stderr. Used by the `progress` skill; the app never runs it.
enum ProgressCommand {
    static func run(_ args: [String]) -> Int32 {
        var repo = FileManager.default.currentDirectoryPath
        var html: String?, template: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--html" where i + 1 < args.count: html = args[i + 1]; i += 1
            case "--template" where i + 1 < args.count: template = args[i + 1]; i += 1
            case let a where !a.hasPrefix("--"): repo = a
            default: return fail("Unknown option \(args[i]). Usage: notchban --progress [repo] [--html out.html --template page.html]")
            }
            i += 1
        }
        var report: ProgressReport
        do { report = try ProgressLoader.report(repo: URL(fileURLWithPath: repo), today: ProgressLoader.today()) } catch {
            return fail("\(error)")
        }
        report.views = report.views.map { var v = $0; v.html = nil; return v }  // the pages stay files here; the app carries them
        for w in report.warnings { FileHandle.standardError.write(Data("warning: \(w)\n".utf8)) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(report) else { return fail("Could not encode the report.") }
        guard let html else {
            FileHandle.standardOutput.write(data + Data("\n".utf8))
            return 0
        }
        guard let template, let page = try? String(contentsOfFile: template, encoding: .utf8), page.contains("/*DATA*/null")
        else { return fail("--html needs --template, a page holding /*DATA*/null.") }
        // the JSON goes into a <script>: no "</" may close it early
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/")
        do { try page.replacingOccurrences(of: "/*DATA*/null", with: json).write(toFile: html, atomically: true, encoding: .utf8) } catch {
            return fail("Could not write \(html): \(error.localizedDescription)")
        }
        print(html)
        return 0
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("notchban: \(message)\n".utf8))
        return 1
    }
}
