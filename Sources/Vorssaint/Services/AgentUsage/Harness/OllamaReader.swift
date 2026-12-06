// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Ollama keeps no session log on this Mac: its plan allowance is read from
/// the local server, which acts only as a credential proxy for Ollama Cloud.
/// The reader exists so `AgentProvider.reader` stays total, and parses nothing.
struct OllamaReader: AgentHarnessReader {
    var provider: AgentProvider { .ollama }

    func parse(_ line: Data, state: inout AgentLogState, now: Date) -> [AgentLogEntry] { [] }
}
