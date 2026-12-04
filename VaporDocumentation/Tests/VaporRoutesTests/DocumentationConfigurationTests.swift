// This source file is part of the Swift.org open source project
//
// Copyright (c) 2026 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for Swift project authors

import XCTest
@testable import VaporRoutes

final class DocumentationConfigurationTests: XCTestCase {
    func testOrderingKeepsUnspecifiedAndNewGroups() throws {
        let configuration = try DocumentationConfiguration(yaml: """
        endpoints:
          order:
            - '/v2/users/' # Prefer the current API.
            - /not-registered
            - /v1/users
        """)
        let routes = ["/health", "/v1/users/:id", "/v2/users", "/admin/users", "/v2/new"].map {
            ExtractedRoute(method: "GET", path: $0, middleware: [], file: "Routes.swift", line: 1)
        }
        let page = HTTPGraph.endpointCuration(module: "App", routes: routes, configuration: configuration)
        XCTAssertEqual(page.components(separatedBy: "\n").filter { $0.hasPrefix("### ") },
                       ["### /v2/users", "### /v1/users", "### /admin/users", "### /health", "### /v2/new"])
    }

    func testHidingAndExclusionMatchPathBoundariesIndependently() throws {
        let configuration = try DocumentationConfiguration(yaml: """
        endpoints:
          hide: [/admin/]
          exclude: [/debug]
        """)
        func route(_ path: String) -> ExtractedRoute {
            .init(method: "GET", path: path, middleware: [], file: "Routes.swift", line: 1)
        }
        XCTAssertTrue(configuration.hides(route("/admin/users/:id")))
        XCTAssertFalse(configuration.excludes(route("/admin/users/:id")))
        XCTAssertFalse(configuration.hides(route("/administrator")))
        XCTAssertTrue(configuration.excludes(route("/debug")))
        XCTAssertTrue(configuration.excludes(route("/debug/logs")))
        XCTAssertFalse(configuration.excludes(route("/debugger")))
    }

    func testInvalidSettingsFailInsteadOfSilentlyUsingDefaults() {
        for yaml in ["endponts: {}", "endpoints: {oder: []}", "endpoints: {hide: /admin}",
                     "endpoints: {hide: [admin]}", "endpoints: {hide: [/a, /a/]}",
                     "endpoints: {hide: [/a], hide: [/b]}", "endpoints: {hide: ['/a*']}",
                     "endpoints: {exclude: [42]}", "endpoints: ["] {
            XCTAssertThrowsError(try DocumentationConfiguration(yaml: yaml), yaml)
        }
        XCTAssertNoThrow(try DocumentationConfiguration(yaml: "# Defaults\n"))
        XCTAssertNoThrow(try DocumentationConfiguration(yaml: "{}"))
    }
}
