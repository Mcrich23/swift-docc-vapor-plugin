// This source file is part of the Swift.org open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for Swift project authors

import Foundation
import XCTest
@testable import VaporDocumentationUtilities

final class VaporRouteDocumentationTests: XCTestCase {
    func testConfigurationDiscoveryPrefersCatalogThenPackage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let catalog = directory.appendingPathComponent("App.docc")
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
        XCTAssertNil(VaporRouteDocumentation.configurationFile(packageDirectory: directory, catalog: catalog))
        let shared = directory.appendingPathComponent(".docc.yaml")
        try "endpoints: {}".write(to: shared, atomically: true, encoding: .utf8)
        XCTAssertEqual(VaporRouteDocumentation.configurationFile(packageDirectory: directory, catalog: catalog), shared)
        let local = catalog.appendingPathComponent(".docc.yaml")
        try "endpoints: {}".write(to: local, atomically: true, encoding: .utf8)
        XCTAssertEqual(VaporRouteDocumentation.configurationFile(packageDirectory: directory, catalog: catalog), local)
    }

    func testNavigationHidingPreservesPagesAndExplicitReferences() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("index"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("data"), withIntermediateDirectories: true)
        let hidden = "/documentation/app/http-get-_2fadmin"
        let visible = "/documentation/app/http-get-_2fitems"
        let hiddenID = "doc://App/documentation/App/HTTP-GET-_2Fadmin"
        let visibleID = "doc://App/documentation/App/HTTP-GET-_2Fitems"
        let page: [String: Any] = [
            "topicSections": [["title": "Admin", "identifiers": [hiddenID]],
                              ["title": "Items", "identifiers": [hiddenID, visibleID]]],
            "seeAlsoSections": [["title": "Related", "identifiers": [hiddenID]]],
            "references": [hiddenID: ["url": hidden]],
        ]
        let index: [String: Any] = ["interfaceLanguages": ["swift": [["path": "/documentation/app", "children": [
            ["title": "Admin", "type": "groupMarker"], ["path": hidden, "type": "httpRequest"],
            ["title": "Items", "type": "groupMarker"], ["path": visible, "type": "httpRequest"],
            ["title": "Trailing", "type": "groupMarker"], ["path": hidden + "/id", "type": "httpParameter"],
        ]]]]]
        let indexFile = directory.appendingPathComponent("index/index.json")
        let pageFile = directory.appendingPathComponent("data/endpoints.json")
        let hiddenFile = directory.appendingPathComponent("data/hidden.json")
        let hiddenPage = Data("{\"abstract\":\"Still accessible\"}".utf8)
        try hiddenPage.write(to: hiddenFile)
        try JSONSerialization.data(withJSONObject: page).write(to: pageFile)
        try JSONSerialization.data(withJSONObject: index).write(to: indexFile)
        try EndpointNavigation.apply(to: directory, hiding: [hidden])
        let filtered = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: pageFile)) as? [String: Any])
        let topics = try XCTUnwrap(filtered["topicSections"] as? [[String: Any]])
        XCTAssertEqual(topics.count, 1)
        XCTAssertEqual(topics.first?["identifiers"] as? [String], [visibleID])
        XCTAssertEqual((filtered["seeAlsoSections"] as? [Any])?.count, 0)
        XCTAssertNotNil((filtered["references"] as? [String: Any])?[hiddenID])
        let filteredIndex = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexFile)) as? [String: Any])
        let languages = try XCTUnwrap(filteredIndex["interfaceLanguages"] as? [String: [[String: Any]]])
        let children = try XCTUnwrap(languages["swift"]?.first?["children"] as? [[String: Any]])
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(children.first?["title"] as? String, "Items")
        XCTAssertEqual(children.last?["path"] as? String, visible)
        XCTAssertEqual(try Data(contentsOf: hiddenFile), hiddenPage)
        let firstPass = try Data(contentsOf: indexFile)
        try EndpointNavigation.apply(to: directory, hiding: [hidden])
        XCTAssertEqual(try Data(contentsOf: indexFile), firstPass)
    }

    func testCatalogPreservesAuthoredContentAndHandlesFilenameCollision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("Original.docc")
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        let authored = original.appendingPathComponent("VaporEndpoints.md")
        try "# Authored endpoints".write(to: authored, atomically: true, encoding: .utf8)
        let generated = directory.appendingPathComponent("generated.md")
        try "# Endpoints".write(to: generated, atomically: true, encoding: .utf8)
        let catalog = try VaporRouteDocumentation.catalog(original: original, generatedPage: generated,
            workingDirectory: directory)
        XCTAssertEqual(try String(contentsOf: authored), "# Authored endpoints")
        XCTAssertEqual(try String(contentsOf: catalog.appendingPathComponent("VaporEndpoints.md")), "# Authored endpoints")
        XCTAssertEqual(try String(contentsOf: catalog.appendingPathComponent("VaporEndpoints-1.md")), "# Endpoints")
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.appendingPathComponent("VaporEndpoints-1.md").path))
    }

    func testBaseURLValidation() throws {
        for url in ["https://api.example.test", "http://localhost:8080/api/v1"] {
            XCTAssertNoThrow(try VaporRouteDocumentation.validate(baseURL: url))
        }
        for url in ["", "/api", "file:///tmp", "https://", "https://user:password@example.test",
                    "https://example.test?key=value", "https://example.test#fragment"] {
            XCTAssertThrowsError(try VaporRouteDocumentation.validate(baseURL: url), url)
        }
    }

    func testFailedExtractionIsNotTreatedAsSuccessfulDocumentation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let graphs = directory.appendingPathComponent("input")
        try FileManager.default.createDirectory(at: graphs, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: graphs.appendingPathComponent("App.symbols.json"))
        let working = directory.appendingPathComponent("working")
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        let stale = working.appendingPathComponent("stale.symbols.json")
        try Data().write(to: stale)
        XCTAssertThrowsError(try VaporRouteDocumentation.generate(executable: URL(fileURLWithPath: "/usr/bin/false"),
            module: "App", sources: [], symbolGraphDirectory: graphs, workingDirectory: working,
            baseURL: "https://example.test", configurationFile: directory.appendingPathComponent(".docc.yaml")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: graphs.appendingPathComponent("App.symbols.json").path))
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: working.appendingPathComponent("request.json"))) as? [String: Any])
        XCTAssertEqual(request["baseURL"] as? String, "https://example.test")
        XCTAssertEqual(request["configurationFile"] as? String, directory.appendingPathComponent(".docc.yaml").path)
    }

    func testSuccessfulProcessMustProduceGraph() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let graphs = directory.appendingPathComponent("input")
        try FileManager.default.createDirectory(at: graphs, withIntermediateDirectories: true)
        XCTAssertThrowsError(try VaporRouteDocumentation.generate(executable: URL(fileURLWithPath: "/usr/bin/true"),
            module: "App", sources: [], symbolGraphDirectory: graphs,
            workingDirectory: directory.appendingPathComponent("working"), baseURL: "https://example.test"))
    }
}
