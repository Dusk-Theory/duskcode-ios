// "Model & effort": the effort slider, search, recent models and every saved provider's
// models. A tap sets them for this chat; a long press offers "Make default" instead.
import DuskCore
import SwiftUI

struct ModelSheet: View {
    let s: Snapshot
    let vm: ChatViewModel
    let show: (Page?) -> Void

    @State private var query = ""
    @State private var typed = ""

    /// What this chat is sent with (its own choices over the defaults).
    private var chat: Settings {
        TurnSettings.resolve(s.settings, policy: s.policy, catalog: PromptCatalog(modes: []), text: "", window: { _ in nil })
    }

    private var chatProfile: ProviderProfile? {
        s.settings.profiles.first { $0.endpoint == chat.endpoint } ?? s.settings.activeProfile
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EffortSlider(effort: s.effort, model: chat.remoteModel) { level in
                var policy = s.policy
                policy.effort = level
                vm.execute(.context(chat: s.active, policy: policy))
            }
            .contextMenu {
                Button(uiString("make_default", table: .settings)) { defaultEffort(s.effort) }
                Button(uiString("follow_default", table: .settings)) { reset(effort: true) }
            }
            if s.policy.provider != nil || s.policy.model != nil || s.policy.effort != nil {
                SheetLink(uiString("follow_default", table: .settings)) { reset(effort: true) }
            }
            if s.settings.profiles.isEmpty {
                Hint(uiString("offline_hint", table: .settings))
            } else {
                SheetField(label: uiString("find_model", table: .settings), value: $query, code: true)
                recents
                ForEach(s.settings.profiles) { profile in section(profile) }
                SheetField(label: uiString("unlisted_model", table: .settings), value: $typed, code: true) {
                    if let profile = chatProfile, !typed.isBlank { pick(typed.trimmingCharacters(in: .whitespaces), profile) }
                }
            }
            SheetRule()
            SheetOption(icon: "gear_six", title: uiString("providers", table: .settings)) { show(.provider) }
        }
    }

    @ViewBuilder private var recents: some View {
        let entries = vm.catalog.recents.compactMap { entry -> (ProviderProfile, String)? in
            guard let profile = s.settings.profiles.first(where: { entry.hasPrefix($0.id + "/") }) else { return nil }
            let model = String(entry.dropFirst(profile.id.count + 1))
            return matches(model) ? (profile, model) : nil
        }
        if !entries.isEmpty {
            SheetSection(uiString("recent_models", table: .settings))
            ForEach(entries, id: \.1) { profile, model in row(model, profile, limit: nil) }
        }
    }

    private func section(_ profile: ProviderProfile) -> some View {
        let models = vm.catalog.models(profile).filter { matches($0.id) }
        return VStack(alignment: .leading, spacing: 0) {
            SheetSection(profile.name)
            if vm.catalog.loading.contains(profile.id), models.isEmpty {
                Hint(uiString("checking", table: .settings))
            } else if let failure = vm.catalog.failures[profile.id] {
                Hint(diagnostic(failure))
            }
            if models.isEmpty, matches(profile.model) { row(profile.model, profile, limit: nil) }
            BoundedScroll(maxHeight: 260) {
                LazyVStack(spacing: 0) {
                    ForEach(models) { model in row(model.id, profile, limit: model.limit) }
                }
            }
        }
        .task(id: profile) { await vm.catalog.load(profile, vm: vm) }
    }

    private func row(_ model: String, _ profile: ProviderProfile, limit: Int?) -> some View {
        let selected = model == chat.remoteModel && profile.endpoint == chat.endpoint
        return SheetOption(icon: "cpu", title: model, selected: selected,
                           hint: limit.map { uiString("model_window", table: .settings, uiNumber($0)) }) { pick(model, profile) }
            .contextMenu {
                Button(uiString("use_in_chat", table: .settings)) { pick(model, profile) }
                Button(uiString("make_default", table: .settings)) { makeDefault(model, profile) }
            }
    }

    private func matches(_ model: String) -> Bool {
        query.isBlank || model.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespaces))
    }

    /// This chat only.
    private func pick(_ model: String, _ profile: ProviderProfile) {
        var policy = s.policy
        policy.provider = profile.id
        policy.model = model
        vm.catalog.remember(model, profile: profile.id)
        vm.execute(.context(chat: s.active, policy: policy)) { show(nil) }
    }

    /// Every chat that follows the default; this one follows it from now on too.
    private func makeDefault(_ model: String, _ profile: ProviderProfile) {
        vm.catalog.remember(model, profile: profile.id)
        if profile.id != s.settings.provider { vm.execute(.selectProvider(id: profile.id)) }
        var settings = s.settings
        settings.remoteModel = model
        vm.execute(.configure(settings: settings, remote: true, key: nil))
        reset(effort: false)
    }

    private func defaultEffort(_ level: String) {
        var settings = s.settings
        settings.effort = level
        settings.sendEffort = level != Settings.defaultEffort
        vm.execute(.configure(settings: settings, remote: s.remote, key: nil))
        reset(effort: true)
    }

    private func reset(effort: Bool) {
        var policy = s.policy
        policy.provider = nil
        policy.model = nil
        if effort { policy.effort = nil }
        vm.execute(.context(chat: s.active, policy: policy))
    }
}

extension Snapshot {
    /// The effort this chat is sent with: its own, else the default (`default` when the
    /// default sends none).
    var effort: String {
        policy.effort ?? (settings.sendEffort ? settings.effort : Settings.defaultEffort)
    }
}
