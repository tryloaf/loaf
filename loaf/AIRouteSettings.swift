import SwiftUI

struct AIRouteSettings: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var accounts: ChatGPTAccounts
    @ObservedObject var claude: ClaudeAccount
    var quickSearch: Bool
    var defaults = false

    private var effectiveProvider: AIProvider {
        AppleIntelligence.resolve(provider.wrappedValue ?? (defaults ? nil : store.preferences.defaultAIProvider))
    }

    private var provider: Binding<AIProvider?> {
        Binding(
            get: {
                defaults
                    ? store.preferences.defaultAIProvider
                    : quickSearch ? store.preferences.quickSearchProvider : store.preferences.aiProvider
            },
            set: {
                if defaults {
                    store.preferences.defaultAIProvider = $0
                    store.preferences.defaultAIModelID = nil
                    store.preferences.defaultAIReasoningEffort = nil
                } else if quickSearch {
                    store.preferences.quickSearchProvider = $0
                    store.preferences.quickSearchModelID = nil
                    store.preferences.quickSearchReasoningEffort = nil
                } else {
                    store.preferences.aiProvider = $0
                    store.preferences.sideChatModelID = nil
                    store.preferences.sideChatReasoningEffort = nil
                }
                store.persistSoon()
            })
    }
    private var model: Binding<String?> {
        Binding(
            get: {
                defaults
                    ? store.preferences.defaultAIModelID
                    : quickSearch ? store.preferences.quickSearchModelID : store.preferences.sideChatModelID
            },
            set: {
                if defaults {
                    store.preferences.defaultAIModelID = $0
                } else if quickSearch {
                    store.preferences.quickSearchModelID = $0
                    if $0 != nil { store.preferences.quickSearchProvider = effectiveProvider }
                } else {
                    store.preferences.sideChatModelID = $0
                    if $0 != nil { store.preferences.aiProvider = effectiveProvider }
                }
                store.persistSoon()
            })
    }
    private var account: ChatGPTAccount {
        accounts.account(
            id: defaults
                ? nil : quickSearch ? store.preferences.quickSearchAccountID : store.preferences.sideChatAccountID)
    }
    private var effort: Binding<String?> {
        Binding(
            get: {
                defaults
                    ? store.preferences.defaultAIReasoningEffort
                    : quickSearch
                        ? store.preferences.quickSearchReasoningEffort : store.preferences.sideChatReasoningEffort
            },
            set: {
                if defaults {
                    store.preferences.defaultAIReasoningEffort = $0
                } else if quickSearch {
                    store.preferences.quickSearchReasoningEffort = $0
                } else {
                    store.preferences.sideChatReasoningEffort = $0
                }
                store.persistSoon()
            })
    }
    var body: some View {
        SelectedValuePicker(
            defaults ? "default provider" : quickSearch ? "quick search provider" : "side chat provider",
            selection: provider,
            selectedTitle: provider.wrappedValue?.title ?? (defaults ? "automatic · prefer on-device" : "use default")
        ) {
            Text(defaults ? "automatic · prefer on-device" : "use default").tag(Optional<AIProvider>.none)
            ForEach(AppleIntelligence.visibleProviders, id: \.self) { Text($0.title).tag(Optional($0)) }
        }
        let chosen = effectiveProvider
        if chosen == .chatgpt || chosen == .claude {
            let models = chosen == .chatgpt ? account.models : claude.models
            SelectedValuePicker(
                "model", selection: model,
                selectedTitle: model.wrappedValue.flatMap { id in
                    models.first { $0.id == id }?.name ?? id + " · unavailable"
                }
                    ?? (defaults || chosen != AppleIntelligence.resolve(store.preferences.defaultAIProvider)
                        ? "account default" : "use default model")
            ) {
                Text(
                    defaults || chosen != AppleIntelligence.resolve(store.preferences.defaultAIProvider)
                        ? "account default" : "use default model"
                ).tag(Optional<String>.none)
                if let saved = model.wrappedValue, !models.contains(where: { $0.id == saved }) {
                    Text(saved + " · unavailable").tag(Optional(saved))
                }
                ForEach(models) { Text($0.name).tag(Optional($0.id)) }
            }.onAppear {
                if chosen == .chatgpt { account.refreshCatalog() } else { claude.refreshCatalog() }
            }
            if chosen == .chatgpt,
                let selected = models.first(where: {
                    $0.id
                        == (model.wrappedValue
                            ?? (defaults || chosen != AppleIntelligence.resolve(store.preferences.defaultAIProvider)
                                ? nil : store.preferences.defaultAIModelID) ?? account.selectedModelID)
                }),
                !selected.reasoningEfforts.isEmpty
            {
                SelectedValuePicker(
                    "thinking effort", selection: effort,
                    selectedTitle: effort.wrappedValue == "model-default"
                        ? "model default" : effort.wrappedValue ?? (defaults ? "model default" : "use default effort")
                ) {
                    Text(defaults ? "model default" : "use default effort").tag(Optional<String>.none)
                    if !defaults { Text("model default").tag(Optional("model-default")) }
                    ForEach(selected.reasoningEfforts, id: \.self) { Text($0).tag(Optional($0)) }
                }
            }
        }
    }
}

struct ChatGPTAccountSettings: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var accounts: ChatGPTAccounts

    private func rule(_ label: String, key: WritableKeyPath<BrowserPreferences, String?>) -> some View {
        SelectedValuePicker(
            label,
            selection: Binding<String?>(
                get: { store.preferences[keyPath: key] },
                set: {
                    store.preferences[keyPath: key] = $0
                    if key == \BrowserPreferences.quickSearchAccountID { store.preferences.quickSearchModelID = nil }
                    if key == \BrowserPreferences.sideChatAccountID { store.preferences.sideChatModelID = nil }
                    if key == \BrowserPreferences.summaryAccountID { store.preferences.summaryModelID = nil }
                    store.persistSoon()
                }),
            selectedTitle: store.preferences[keyPath: key].map { id in
                guard let index = accounts.accounts.firstIndex(where: { $0.connectionID == id }) else {
                    return "connection unavailable on this Mac"
                }
                let account = accounts.accounts[index]
                return (account.email ?? "account \(index + 1)") + (account.connected ? "" : " · disconnected")
            } ?? "first connected account"
        ) {
            Text("first connected account").tag(Optional<String>.none)
            if let saved = store.preferences[keyPath: key],
                !accounts.accounts.contains(where: { $0.connectionID == saved })
            {
                Text("connection unavailable on this Mac").tag(Optional(saved))
            }
            ForEach(Array(accounts.accounts.enumerated()), id: \.element.connectionID) { index, account in
                Text((account.email ?? "account \(index + 1)") + (account.connected ? "" : " · disconnected"))
                    .tag(Optional(account.connectionID))
            }
        }
    }
    var body: some View {
        ForEach(accounts.accounts, id: \.connectionID) { account in
            VStack(alignment: .leading, spacing: 10) {
                ChatGPTConnectionView(account: account, showModel: false)
                    .onAppear { account.refreshCatalog() }
                if account !== accounts.accounts.first && account.canForgetConnection {
                    Button("remove connection") {
                        guard accounts.remove(account) else { return }
                        if store.preferences.quickSearchAccountID == account.connectionID {
                            store.preferences.quickSearchAccountID = nil
                        }
                        if store.preferences.sideChatAccountID == account.connectionID {
                            store.preferences.sideChatAccountID = nil
                        }
                        if store.preferences.summaryAccountID == account.connectionID {
                            store.preferences.summaryAccountID = nil
                        }
                        store.persistSoon()
                    }
                }
            }
        }
        Button("add ChatGPT account") { accounts.add() }
            .disabled(accounts.accounts.contains { $0.connecting || $0.disconnecting })
        Text(
            "choose a different account on the ChatGPT sign-in page. credentials stay in Keychain. questions and approved context go to OpenAI through the assigned account."
        )
        .font(.caption).foregroundStyle(.secondary)
        Group {
            rule("quick search account", key: \.quickSearchAccountID)
            rule("side chat account", key: \.sideChatAccountID)
            rule("page summary account", key: \.summaryAccountID)
        }.id("chatgpt-account-rules")
        Text(
            "these rules apply when ChatGPT is used. an assigned account must be connected; usage limits belong to your ChatGPT plan or credits."
        )
        .font(.caption).foregroundStyle(.secondary)
    }
}
