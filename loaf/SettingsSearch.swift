import Foundation

struct SettingsSearchResult: Identifiable {
    let id: String
    let section: String
    let title: String
    let keywords: String
    var websiteOrigin: String? = nil
}

enum SettingsSearch {
    static let entries: [SettingsSearchResult] = [
        .init(
            id: "new-tabs-at-top", section: "general", title: "add new tabs at the top",
            keywords: "order insert bottom position"),
        .init(
            id: "download-cache", section: "general", title: "remove cached transfers after",
            keywords: "downloads cleanup cache retention days"),
        .init(
            id: "icloud-sync", section: "sync", title: "sync with iCloud · experimental",
            keywords: "cloud Mac devices sidebar profiles pinned tabs groups preferences other Macs experimental"),
        .init(
            id: "automatic-update-checks", section: "general", title: "check for updates automatically",
            keywords: "software Sparkle periodic background reminder version"),
        .init(
            id: "automatic-updates", section: "general", title: "install updates automatically",
            keywords: "software Sparkle download install version"),
        .init(
            id: "pinned-layout", section: "general", title: "pinned tab layout", keywords: "grid list sidebar pins rows"
        ),
        .init(
            id: "restore", section: "general", title: "restore windows and tabs",
            keywords: "startup launch session reopen"),
        .init(
            id: "quit-warning", section: "general", title: "warn before quitting",
            keywords: "quit exit confirmation unsaved work command q"),
        .init(
            id: "sleep-tabs", section: "general", title: "sleep idle tabs",
            keywords: "memory performance suspend unload battery thirty minutes"),
        .init(
            id: "custom-new-tab", section: "general", title: "custom new tab URL",
            keywords: "homepage start page website"),
        .init(
            id: "browsing-time", section: "advanced", title: "local browsing time",
            keywords: "tracking screen time private consent statistics widgets"),
        .init(
            id: "power-saver", section: "advanced", title: "power saver",
            keywords: "battery low power energy percentage background menu"),
        .init(
            id: "performance-indicator", section: "advanced", title: "performance indicator",
            keywords:
                "game mode power saver battery icon traffic lights header show visibility when active always never hide"
        ),
        .init(
            id: "game-mode", section: "advanced", title: "game mode",
            keywords: "gaming performance fps frame rate latency power"),
        .init(
            id: "import-data", section: "profiles", title: "import browsing data",
            keywords: "profile cookies history bookmarks export migrate full disk access"),
        .init(
            id: "web-notifications", section: "websites", title: "website notifications",
            keywords: "permission alerts notifications"),
        .init(
            id: "download-permissions", section: "websites", title: "ask before downloading from a new site",
            keywords: "downloads permission prompt allow block domain subdomain private"),
        .init(
            id: "link-preview", section: "general", title: "show link preview on hover",
            keywords: "link destination url hover status bar toast preview"),
        .init(id: "link-groups", section: "general", title: "browsing trails", keywords: "links groups tab history"),
        .init(
            id: "tint-wonderbar", section: "appearance", title: "tint wonderbar",
            keywords: "omnibar theme container background colour color"),
        .init(
            id: "resize-transition", section: "appearance", title: "soften sidebar resizing",
            keywords: "blur fade page transitions sidebar width animation resize"),
        .init(
            id: "applescript", section: "advanced", title: "JavaScript from AppleScript",
            keywords: "automation scripting"),
        .init(
            id: "haptics", section: "general", title: "trackpad haptics", keywords: "feedback vibration touch tactile"),
        .init(id: "icon-style", section: "appearance", title: "icons",
              keywords: "loaf system SF Symbols SFSymbols Golzheim icon style symbols"),
        .init(id: "system-password-picker", section: "passwords", title: "iCloud Passwords picker (experimental)",
              keywords: "apple system native autofill passwords keychain"),
        .init(id: "appearance", section: "appearance", title: "appearance", keywords: "light dark system theme"),
        .init(
            id: "sidebar-only-chrome", section: "appearance", title: "sidebar-only titlebar",
            keywords: "hide titlebar toolbar traffic lights gray grey dots window controls hover"),
        .init(
            id: "searchable-context-menus", section: "advanced", title: "searchable context menus",
            keywords: "right click search filter actions menu"),
        .init(
            id: "capitalize-menus", section: "advanced", title: "capitalize menu labels",
            keywords: "context menus menu bar uppercase lowercase title case normal capitalization"),
        .init(
            id: "page-margins", section: "appearance", title: "keep page margins when sidebar is hidden",
            keywords: "rounded border edges detection background inset padding compact sidebar-only"),
        .init(
            id: "profile-color", section: "appearance", title: "profile color",
            keywords:
                "theme tint intensity custom colour picker palette sidebar subtle balanced rich window transparency translucent glass frosted"
        ),
        .init(
            id: "default-browser", section: "general", title: "default browser",
            keywords: "open links default application"),
        .init(
            id: "start-page", section: "general", title: "customize start page",
            keywords: "widgets background wallpaper favorites clock notes sidebar weather"),
        .init(
            id: "sidebar-weather", section: "sidebar", title: "show weather in sidebar",
            keywords: "compact forecast widget"),
        .init(
            id: "weather", section: "sidebar", title: "weather city and provider",
            keywords: "forecast location fahrenheit celsius temperature weatherkit"),
        .init(
            id: "google-suggestions", section: "search", title: "search suggestions",
            keywords: "autocomplete wonderbar prediction Google DuckDuckGo Wikipedia provider"),
        .init(
            id: "alternate-search", section: "search", title: "alternate search shortcut",
            keywords: "provider redirect perplexity custom command return quick answer chatgpt luna ask loaf"),
        .init(
            id: "ai-features", section: "intelligence", title: "intelligence features and answer provider",
            keywords:
                "ai artificial intelligence apple intelligence chatgpt claude local on device ask loaf disable models"),
        .init(
            id: "default-ai-model", section: "intelligence", title: "default AI provider, model and thinking effort",
            keywords: "default intelligence models reasoning inherited quick search chat"),
        .init(
            id: "quick-search-model", section: "intelligence", title: "quick search provider and model",
            keywords: "automatic apple intelligence chatgpt claude fast thinking ai"),
        .init(
            id: "side-chat-model", section: "intelligence", title: "side chat provider and model",
            keywords: "automatic apple intelligence chatgpt claude thinking ai"),
        .init(
            id: "ai-search-engine", section: "intelligence", title: "AI web search engine",
            keywords: "google duckduckgo bing tools sources provider"),
        .init(
            id: "chatgpt-account-rules", section: "intelligence", title: "ChatGPT account rules",
            keywords: "multiple accounts routing quick search side chat summaries connections"),
        .init(
            id: "summaries", section: "intelligence", title: "page summaries",
            keywords: "tl dr tldr summarize summary model luna apple intelligence claude"),
        .init(
            id: "chatgpt-connection", section: "intelligence", title: "ChatGPT accounts",
            keywords: "connect multiple accounts sign in model luna usage rules routing"),
        .init(
            id: "claude-connection", section: "intelligence", title: "Claude connection",
            keywords: "anthropic api key billing model connect"),
        .init(
            id: "side-chat-password", section: "intelligence", title: "require password to use side chat",
            keywords: "password authentication unlock touch id protect chat"),
        .init(
            id: "saved-chats", section: "intelligence", title: "saved chats",
            keywords: "sync transcripts icloud encrypted"),
        .init(
            id: "site-discovery", section: "search", title: "remote site discovery",
            keywords: "popular websites catalog suggestions"),
        .init(
            id: "profiles", section: "profiles", title: "profiles and personalization",
            keywords: "name emoji icon tint color edit delete remove container private"),
        .init(
            id: "websites", section: "websites", title: "saved website decisions",
            keywords: "site permissions camera microphone javascript autoplay zoom open apps automatic ask deny block"),
        .init(
            id: "external-app-links", section: "websites", title: "app links",
            keywords:
                "external local applications app-wide all profiles always automatic open ask never block reset defaults handlers"
        ),
        .init(
            id: "pointerCapture", section: "websites", title: "allow websites to capture the pointer",
            keywords: "mouse cursor lock pointer capture games escape"),
        .init(
            id: "blocker", section: "privacy", title: "block ads and trackers",
            keywords: "adblock privacy content blocking exceptions"),
        .init(id: "filters", section: "privacy", title: "update blocking filters", keywords: "adguard ads trackers"),
        .init(
            id: "cookies", section: "privacy", title: "allow and manage cookies",
            keywords: "cookie storage website data sign out delete"),
        .init(
            id: "clear", section: "privacy", title: "clear browsing data",
            keywords: "delete erase history cache cookies downloads timeframe"),
        .init(
            id: "save-passwords", section: "passwords", title: "offer to save login passwords",
            keywords: "credentials keychain remember login"),
        .init(
            id: "autofill", section: "passwords", title: "suggest saved logins",
            keywords: "autofill password username email fill"),
        .init(
            id: "saved-passwords", section: "passwords", title: "saved passwords",
            keywords:
                "reveal delete username keychain credentials import csv password manager generate copy edit touch id"),
        .init(
            id: "extensions", section: "extensions", title: "installed extensions",
            keywords: "plugins chrome disable enable remove compatibility"),
        .init(
            id: "install-extension", section: "extensions", title: "install an extension",
            keywords: "chrome web store crx unpacked folder package"),
        .init(
            id: "developer", section: "advanced", title: "developer menu and inspection",
            keywords: "inspect devtools console source debug"),
        .init(
            id: "inspector-mode", section: "advanced", title: "web inspector placement",
            keywords: "devtools inline dock detached separate window"),
        .init(
            id: "identity", section: "advanced", title: "default browser identity",
            keywords: "user agent safari desktop automatic webkit"),
    ]
    static func results(
        for query: String, websiteOrigins: [String] = [], hasInternalBattery: Bool = true,
        applicationNames: [String] = []
    ) -> [SettingsSearchResult] {
        let words = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return [] }
        func stem(_ word: String) -> String { word.count > 4 && word.hasSuffix("s") ? String(word.dropLast()) : word }
        let websites = websiteOrigins.map { origin in
            SettingsSearchResult(
                id: origin, section: "websites", title: BrowserAddress.visible(origin),
                keywords: "saved website site permissions " + origin, websiteOrigin: origin)
        }
        return (entries + websites).filter { entry in
            guard hasInternalBattery || entry.id != "power-saver" else { return false }
            let apps = entry.id == "external-app-links" ? " " + applicationNames.joined(separator: " ") : ""
            let terms = (entry.title + " " + entry.section + " " + entry.keywords + apps).lowercased()
            let vocabulary = terms.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { stem(String($0)) }
            return words.allSatisfy { word in vocabulary.contains { $0.contains(stem(word)) } }
        }.sorted { left, right in
            let a = words.filter { left.title.contains($0) }.count
            let b = words.filter { right.title.contains($0) }.count
            return a == b ? left.title < right.title : a > b
        }
    }
}
