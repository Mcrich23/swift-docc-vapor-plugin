// This source file is part of the Swift.org open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for Swift project authors

import Foundation

/// Removes web navigation entries while retaining rendered pages and explicit links.
enum EndpointNavigation {
    static func apply(to archive: URL, hiding paths: Set<String>) throws {
        guard !paths.isEmpty else { return }
        func hidden(_ value: String) -> Bool {
            let path = (URLComponents(string: value)?.path ?? value).lowercased()
            return paths.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        func renderContent(_ value: Any, changed: inout Bool) -> Any {
            if var object = value as? [String: Any] {
                for (key, value) in object {
                    if key == "identifiers", let identifiers = value as? [String] {
                        let visible = identifiers.filter { !hidden($0) }
                        if visible.count != identifiers.count { changed = true }
                        object[key] = visible
                    } else if key != "references" {
                        object[key] = renderContent(value, changed: &changed)
                    }
                }
                return object
            }
            if let array = value as? [Any] {
                return array.compactMap { element -> Any? in
                    let updated = renderContent(element, changed: &changed)
                    if let section = updated as? [String: Any], let ids = section["identifiers"] as? [String], ids.isEmpty {
                        changed = true
                        return nil
                    }
                    return updated
                }
            }
            return value
        }
        func navigator(_ nodes: [[String: Any]], changed: inout Bool) -> [[String: Any]] {
            var visible: [[String: Any]] = []
            for var node in nodes {
                if let path = node["path"] as? String, hidden(path) {
                    changed = true
                    continue
                }
                if let children = node["children"] as? [[String: Any]] {
                    node["children"] = navigator(children, changed: &changed)
                }
                visible.append(node)
            }
            var result: [[String: Any]] = []
            for node in visible.reversed() {
                if node["type"] as? String == "groupMarker",
                   result.isEmpty || result.last?["type"] as? String == "groupMarker" {
                    changed = true
                    continue
                }
                result.append(node)
            }
            return result.reversed()
        }
        func rewrite(_ file: URL, transform: (Any, inout Bool) -> Any) throws {
            let original = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
            var changed = false
            let updated = transform(original, &changed)
            if changed {
                try JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys, .withoutEscapingSlashes])
                    .write(to: file, options: .atomic)
            }
        }
        let data = archive.appendingPathComponent("data")
        guard let files = FileManager.default.enumerator(at: data, includingPropertiesForKeys: nil) else {
            throw VaporRouteExtractionError("Cannot read rendered documentation at \(data.path).")
        }
        for case let file as URL in files where file.pathExtension == "json" {
            try rewrite(file, transform: renderContent)
        }
        try rewrite(archive.appendingPathComponent("index/index.json")) { value, changed in
            guard var index = value as? [String: Any], let languages = index["interfaceLanguages"] as? [String: [[String: Any]]] else {
                return value
            }
            index["interfaceLanguages"] = languages.mapValues { navigator($0, changed: &changed) }
            return index
        }
    }
}

/// Reapplies navigation rules when DocC preview replaces its generated index.
final class EndpointNavigationPreview {
    private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "vapor-docc-navigation"))

    init(archive: URL, hiddenPaths: Set<String>) {
        let index = archive.appendingPathComponent("index/index.json")
        var lastUpdate: Date?
        var lastFailure: Date?
        timer.schedule(deadline: .now(), repeating: .milliseconds(250))
        timer.setEventHandler {
            guard !hiddenPaths.isEmpty,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: index.path),
                  let updated = attributes[.modificationDate] as? Date, updated != lastUpdate else { return }
            do {
                try EndpointNavigation.apply(to: archive, hiding: hiddenPaths)
                lastUpdate = try FileManager.default.attributesOfItem(atPath: index.path)[.modificationDate] as? Date
                lastFailure = nil
            } catch {
                if lastFailure != updated {
                    FileHandle.standardError.write(Data("warning: Unable to apply endpoint navigation settings: \(error)\n".utf8))
                    lastFailure = updated
                }
            }
        }
        timer.resume()
    }

    deinit { timer.cancel() }
}
