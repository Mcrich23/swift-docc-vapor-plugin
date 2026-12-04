// This source file is part of the Swift.org open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for Swift project authors

import Foundation
import Yams

/// Optional presentation and exclusion rules for automatically discovered endpoints.
public struct DocumentationConfiguration {
    public var order: [String] = []
    public var hidden: [String] = []
    public var excluded: [String] = []

    public init() {}

    public init(yaml: String) throws {
        if let node = try Yams.compose(yaml: yaml) {
            func validateKeys(_ node: Node) throws {
                guard let mapping = node.mapping else { return }
                var keys = Set<String>()
                for (key, value) in mapping {
                    guard let key = key.string, keys.insert(key).inserted else {
                        throw ExtractionError(".docc.yaml contains a duplicate or non-string mapping key.")
                    }
                    try validateKeys(value)
                }
            }
            try validateKeys(node)
        }
        guard let value = try Yams.load(yaml: yaml) else { return }
        guard let root = value as? [String: Any], Set(root.keys).isSubset(of: ["endpoints"]) else {
            throw ExtractionError(".docc.yaml expects an 'endpoints' mapping and no other top-level keys.")
        }
        guard let value = root["endpoints"] else { return }
        guard let endpoints = value as? [String: Any],
              Set(endpoints.keys).isSubset(of: ["order", "hide", "exclude"]) else {
            throw ExtractionError(".docc.yaml endpoints supports only 'order', 'hide', and 'exclude' lists.")
        }
        func paths(_ key: String) throws -> [String] {
            guard let value = endpoints[key] else { return [] }
            guard let paths = value as? [String], paths.allSatisfy({
                $0.hasPrefix("/") && !$0.contains("//") && !$0.contains("?") && !$0.contains("#")
                    && !$0.contains("*") && !$0.contains(where: { $0.isWhitespace })
            }) else {
                throw ExtractionError(".docc.yaml endpoints.\(key) must be a list of absolute route paths without wildcards, queries, or fragments.")
            }
            let normalized = paths.map { path -> String in
                var path = path
                while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
                return path
            }
            guard Set(normalized).count == normalized.count else {
                throw ExtractionError(".docc.yaml endpoints.\(key) contains duplicate paths.")
            }
            return normalized
        }
        order = try paths("order")
        hidden = try paths("hide")
        excluded = try paths("exclude")
    }

    /// Match complete path components, so `/items` doesn't also match `/items-old`.
    public func matches(_ path: String, prefixes: [String]) -> Bool {
        prefixes.contains { $0 == "/" || path == $0 || path.hasPrefix($0 + "/") }
    }

    public func excludes(_ route: ExtractedRoute) -> Bool { matches(route.path, prefixes: excluded) }
    public func hides(_ route: ExtractedRoute) -> Bool { matches(route.path, prefixes: hidden) }
}
