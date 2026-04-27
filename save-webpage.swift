#!/usr/bin/env swift

import AppKit
import CoreFoundation
import Foundation
import WebKit

var processExitCode: Int32 = 0
var retainedExporter: AnyObject?
var retainedAppDelegate: AnyObject?

enum OutputFormat: String {
    case pdf
    case webarchive

    var fileExtension: String {
        switch self {
        case .pdf:
            return "pdf"
        case .webarchive:
            return "webarchive"
        }
    }
}

enum ExtraOutputFormat: String {
    case txt
    case png
    case pdf

    var fileExtension: String {
        rawValue
    }
}

struct Options {
    let input: String
    let format: OutputFormat
    let outputPath: String?
    let waitSeconds: TimeInterval
    let width: CGFloat
    let extraOutputs: Set<ExtraOutputFormat>
}

enum CliError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let value):
            return value
        }
    }
}

func printUsage() {
    let usage = """
    Gebruik:
      ./save-webpage.swift <url-of-pad> [--format pdf|webarchive] [--output BESTAND] [--wait SECONDEN] [--width PIXELS] [--txt] [--png] [--also-pdf]

    Voorbeelden:
      ./save-webpage.swift https://example.com --format pdf
      ./save-webpage.swift https://example.com --format webarchive --also-pdf --txt --png
      ./save-webpage.swift ./pagina.html --output ./uitvoer/pagina.pdf --wait 1.5 --txt
    """

    print(usage)
}

func parseOptions(arguments: [String]) throws -> Options {
    if arguments.isEmpty || arguments.contains("--help") || arguments.contains("-h") {
        printUsage()
        exit(0)
    }

    let input = arguments[0]
    var format: OutputFormat = .pdf
    var outputPath: String?
    var waitSeconds: TimeInterval = 2
    var width: CGFloat = 1280
    var extraOutputs = Set<ExtraOutputFormat>()

    var index = 1
    while index < arguments.count {
        let argument = arguments[index]

        switch argument {
        case "--format":
            index += 1
            guard index < arguments.count, let value = OutputFormat(rawValue: arguments[index]) else {
                throw CliError.message("Ongeldige waarde voor --format. Gebruik pdf of webarchive.")
            }
            format = value
        case "--output":
            index += 1
            guard index < arguments.count else {
                throw CliError.message("Geef een bestandsnaam op na --output.")
            }
            outputPath = arguments[index]
        case "--wait":
            index += 1
            guard index < arguments.count, let value = TimeInterval(arguments[index]), value >= 0 else {
                throw CliError.message("Geef een niet-negatief getal op na --wait.")
            }
            waitSeconds = value
        case "--width":
            index += 1
            guard index < arguments.count, let value = Double(arguments[index]), value >= 320 else {
                throw CliError.message("Geef een breedte van minstens 320 pixels op na --width.")
            }
            width = CGFloat(value)
        case "--txt":
            extraOutputs.insert(.txt)
        case "--png":
            extraOutputs.insert(.png)
        case "--also-pdf":
            extraOutputs.insert(.pdf)
        default:
            throw CliError.message("Onbekende optie: \(argument)")
        }

        index += 1
    }

    return Options(
        input: input,
        format: format,
        outputPath: outputPath,
        waitSeconds: waitSeconds,
        width: width,
        extraOutputs: extraOutputs
    )
}

func resolveInputURL(from input: String) throws -> URL {
    if let url = URL(string: input), let scheme = url.scheme, !scheme.isEmpty {
        return url
    }

    let expandedPath = NSString(string: input).expandingTildeInPath
    let fileURL = URL(fileURLWithPath: expandedPath)

    guard FileManager.default.fileExists(atPath: fileURL.path) else {
        throw CliError.message("Gebruik een volledige URL met schema (zoals https://...) of een bestaand lokaal pad.")
    }

    return fileURL.standardizedFileURL
}

func defaultOutputURL(for sourceURL: URL, format: OutputFormat) -> URL {
    let baseName: String

    if sourceURL.isFileURL {
        baseName = sourceURL.deletingPathExtension().lastPathComponent
    } else if let host = sourceURL.host, !host.isEmpty {
        baseName = host.replacingOccurrences(of: ":", with: "_")
    } else {
        baseName = "webpage"
    }

    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(baseName)
        .appendingPathExtension(format.fileExtension)
}

func outputURL(from options: Options, sourceURL: URL) -> URL {
    if let explicit = options.outputPath {
        let expandedPath = NSString(string: explicit).expandingTildeInPath
        return URL(fileURLWithPath: expandedPath)
    }

    return defaultOutputURL(for: sourceURL, format: options.format)
}

func extraOutputURL(for extraOutput: ExtraOutputFormat, mainOutputURL: URL) -> URL {
    mainOutputURL.deletingPathExtension().appendingPathExtension(extraOutput.fileExtension)
}

final class Exporter: NSObject, WKNavigationDelegate {
    private let options: Options
    private let sourceURL: URL
    private let destinationURL: URL
    private let webView: WKWebView
    private let window: NSWindow

    private(set) var exitCode: Int32 = 0
    private var exportTask: Task<Void, Never>?

    init(options: Options, sourceURL: URL, destinationURL: URL) {
        self.options = options
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL

        let frame = NSRect(x: 0, y: 0, width: options.width, height: 900)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        self.webView = WKWebView(frame: frame, configuration: configuration)
        self.window = NSWindow(contentRect: frame, styleMask: [], backing: .buffered, defer: false)

        super.init()

        self.window.setContentSize(frame.size)
        self.window.contentView = self.webView
        self.window.isReleasedWhenClosed = false
        self.window.orderOut(nil)
        self.webView.navigationDelegate = self
    }

    func start() {
        let request = URLRequest(url: sourceURL)
        webView.load(request)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        exportTask?.cancel()
        exportTask = Task { @MainActor in
            do {
                if options.waitSeconds > 0 {
                    try await Task.sleep(nanoseconds: UInt64(options.waitSeconds * 1_000_000_000))
                }

                let savedURLs = try await exportLoadedPage()
                for savedURL in savedURLs {
                    print("Opgeslagen naar \(savedURL.path)")
                }
                finish(with: 0)
            } catch {
                fail(with: error)
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(with: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(with: error)
    }

    private func finish(with code: Int32) {
        exitCode = code
        processExitCode = code
        stopApplicationLoop()
    }

    private func fail(with error: Error) {
        if exitCode == 0 {
            exitCode = 1
            processExitCode = 1
            fputs("Fout: \(error.localizedDescription)\n", stderr)
        }
        stopApplicationLoop()
    }

    private func stopApplicationLoop() {
        let app = NSApplication.shared
        app.stop(nil)

        if let event = NSEvent.otherEvent(
            with: .applicationDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 0,
            data1: 0,
            data2: 0
        ) {
            app.postEvent(event, atStart: false)
        }
    }

    private func pageSize() async throws -> CGSize {
        let script = """
        (() => {
          const body = document.body;
          const html = document.documentElement;
          const width = Math.max(
            body ? body.scrollWidth : 0,
            body ? body.offsetWidth : 0,
            html ? html.clientWidth : 0,
            html ? html.scrollWidth : 0,
            html ? html.offsetWidth : 0
          );
          const height = Math.max(
            body ? body.scrollHeight : 0,
            body ? body.offsetHeight : 0,
            html ? html.clientHeight : 0,
            html ? html.scrollHeight : 0,
            html ? html.offsetHeight : 0
          );
          return { width, height };
        })();
        """

        let result = try await webView.evaluateJavaScript(script)
        guard
            let dictionary = result as? [String: Any],
            let width = dictionary["width"] as? Double,
            let height = dictionary["height"] as? Double
        else {
            return CGSize(width: options.width, height: 900)
        }

        return CGSize(width: max(options.width, CGFloat(width)), height: max(900, CGFloat(height)))
    }

    private func exportLoadedPage() async throws -> [URL] {
        let parentDirectory = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true)

        var savedURLs = [URL]()

        switch options.format {
        case .pdf:
            try await exportPDF(to: destinationURL)
        case .webarchive:
            try await exportWebArchive()
        }

        savedURLs.append(destinationURL)

        if options.extraOutputs.contains(.pdf), options.format != .pdf {
            let pdfURL = extraOutputURL(for: .pdf, mainOutputURL: destinationURL)
            try await exportPDF(to: pdfURL)
            savedURLs.append(pdfURL)
        }

        if options.extraOutputs.contains(.txt) {
            let textURL = extraOutputURL(for: .txt, mainOutputURL: destinationURL)
            try await exportText(to: textURL)
            savedURLs.append(textURL)
        }

        if options.extraOutputs.contains(.png) {
            let pngURL = extraOutputURL(for: .png, mainOutputURL: destinationURL)
            try await exportPNG(to: pngURL)
            savedURLs.append(pngURL)
        }

        return savedURLs
    }

    private func exportPDF(to outputURL: URL) async throws {
        let size = try await prepareFullPageRender()
        let configuration = WKPDFConfiguration()
        configuration.rect = CGRect(origin: .zero, size: size)

        let data: Data = try await withCheckedThrowingContinuation { continuation in
            webView.createPDF(configuration: configuration) { result in
                switch result {
                case .success(let data):
                    continuation.resume(returning: data)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }

        try data.write(to: outputURL, options: Data.WritingOptions.atomic)
    }

    private func exportWebArchive() async throws {
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            webView.createWebArchiveData { result in
                switch result {
                case .success(let data):
                    continuation.resume(returning: data)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }

        try data.write(to: destinationURL, options: Data.WritingOptions.atomic)
    }

    private func exportText(to textURL: URL) async throws {
        let payload = try await textPayload()
        guard let data = payload.data(using: .utf8) else {
            throw CliError.message("Kon de tekstuitvoer niet coderen als UTF-8.")
        }
        try data.write(to: textURL, options: Data.WritingOptions.atomic)
    }

    private func exportPNG(to pngURL: URL) async throws {
        let size = try await prepareFullPageRender()
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(origin: .zero, size: size)

        let image: NSImage = try await withCheckedThrowingContinuation { continuation in
            webView.takeSnapshot(with: configuration) { image, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                guard let image else {
                    continuation.resume(throwing: CliError.message("WebKit leverde geen PNG-snapshot op."))
                    return
                }

                continuation.resume(returning: image)
            }
        }

        guard
            let tiffData = image.tiffRepresentation,
            let representation = NSBitmapImageRep(data: tiffData),
            let pngData = representation.representation(using: .png, properties: [:])
        else {
            throw CliError.message("Kon het snapshot niet omzetten naar PNG.")
        }

        try pngData.write(to: pngURL, options: Data.WritingOptions.atomic)
    }

    private func prepareFullPageRender() async throws -> CGSize {
        let size = try await pageSize()
        webView.setFrameSize(size)
        window.setContentSize(size)
        try await Task.sleep(nanoseconds: 300_000_000)
        return size
    }

    private func textPayload() async throws -> String {
        let script = """
        (() => {
          const bodyText = document.body ? document.body.innerText : "";
          const rootText = document.documentElement ? document.documentElement.innerText : "";
          return {
            title: document.title || "",
            text: bodyText || rootText || ""
          };
        })();
        """

        let result = try await webView.evaluateJavaScript(script)
        let details = result as? [String: Any]
        let title = (details?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = (details?["text"] as? String)?.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var lines = ["URL: \(sourceURL.absoluteString)"]
        if !title.isEmpty {
            lines.append("Titel: \(title)")
        }
        lines.append("")
        lines.append(text)
        return lines.joined(separator: "\n")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let onLaunch: @MainActor () -> Void

    init(onLaunch: @escaping @MainActor () -> Void) {
        self.onLaunch = onLaunch
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            onLaunch()
        }
    }
}

do {
    let options = try parseOptions(arguments: Array(CommandLine.arguments.dropFirst()))
    let sourceURL = try resolveInputURL(from: options.input)
    let destinationURL = outputURL(from: options, sourceURL: sourceURL)

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let delegate = AppDelegate {
        let exporter = Exporter(options: options, sourceURL: sourceURL, destinationURL: destinationURL)
        retainedExporter = exporter
        exporter.start()
    }
    retainedAppDelegate = delegate
    app.delegate = delegate
    app.run()
    exit(processExitCode)
} catch {
    fputs("Fout: \(error.localizedDescription)\n", stderr)
    printUsage()
    exit(1)
}
