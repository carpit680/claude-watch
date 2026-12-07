import SwiftUI
import WatchKit

#if DEBUG
/// A hands-free walk through the app in demo mode, for recording App Review videos in the
/// simulator: launch with `-tour`. Debug builds only.
@MainActor
final class Tour: ObservableObject {
    static let shared = Tour()
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-tour") }

    enum Screen { case pair, usage, settings }

    // Each step is a counter the screens watch, so nothing is reset while a view updates.
    @Published var screen: Screen?
    @Published var showChoices = 0
    @Published var pick = 0
    @Published var newSession = 0
    @Published var back = 0
    @Published var reload = 0
    var option = ""
    var newSessionText = ""

    func run() async {
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        let darkMode = SessionRoute(id: "00000000-0000-4000-8000-000000000001", title: "Add dark mode to settings")
        let flakyTest = SessionRoute(id: "00000000-0000-4000-8000-000000000002", title: "Fix flaky checkout test")

        await wait(4)
        screen = .pair                       // Pair with your Mac: the pair screen types 000 000 and closes itself
        await wait(7)
        reload += 1                          // the sample sessions
        await wait(4)
        Router.shared.open = darkMode        // a session waiting on a question
        await wait(3)
        showChoices += 1                     // its answer buttons
        await wait(2.5)
        option = "Yes, follow system"
        pick += 1                            // answer with a button
        await wait(5)
        back += 1
        await wait(2)
        newSessionText = "Run the tests and fix any failures"
        newSession += 1
        await wait(5)
        back += 1
        await wait(2)
        Router.shared.open = flakyTest       // a session busy on the Mac
        await wait(4)
        back += 1
        await wait(2)
        screen = .usage
        await wait(4)
        back += 1
        await wait(1.5)
        screen = .settings
        await wait(4)
        back += 1
    }

    func binding(_ target: Screen) -> Binding<Bool> {
        Binding(get: { self.screen == target }, set: { if !$0, self.screen == target { self.screen = nil } })
    }
}
#endif

extension View {
    /// The session list's side of the tour: pushes screens, goes back, starts a session, reloads.
    func tourHooks(back: @escaping () -> Void, reload: @escaping () async -> Void, start: @escaping (String) async -> Void,
                   usage: @escaping () -> UsageView) -> some View {
        #if DEBUG
        modifier(TourListHooks(back: back, reload: reload, start: start, usage: usage))
        #else
        self
        #endif
    }

    /// A session's side of the tour: shows the answer buttons, then taps one.
    func tourPick(_ proxy: ScrollViewProxy, _ pick: @escaping (String) -> Void) -> some View {
        #if DEBUG
        onReceive(Tour.shared.$showChoices.dropFirst()) { _ in
            withAnimation { proxy.scrollTo("choices", anchor: .center) }
        }
        .onReceive(Tour.shared.$pick.dropFirst()) { _ in pick(Tour.shared.option) }
        #else
        self
        #endif
    }

    /// The pair screen's side of the tour: types the demo code a digit at a time.
    func tourTypeCode(_ type: @escaping (Character) -> Void, done: @escaping () async -> Void) -> some View {
        #if DEBUG
        task {
            guard Tour.isOn else { return }
            try? await Task.sleep(for: .seconds(1.2))
            for digit in Demo.code {
                WKInterfaceDevice.current().play(.click)
                type(digit)
                try? await Task.sleep(for: .seconds(0.5))
            }
            await done()
        }
        #else
        self
        #endif
    }
}

#if DEBUG
private struct TourListHooks: ViewModifier {
    @ObservedObject private var tour = Tour.shared
    let back: () -> Void
    let reload: () async -> Void
    let start: (String) async -> Void
    let usage: () -> UsageView

    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: tour.binding(.pair)) { PairView() }
            .navigationDestination(isPresented: tour.binding(.usage)) { usage() }
            .navigationDestination(isPresented: tour.binding(.settings)) { SettingsView() }
            .onReceive(tour.$back.dropFirst()) { _ in
                tour.screen = nil
                back()
            }
            .onReceive(tour.$reload.dropFirst()) { _ in Task { await reload() } }
            .onReceive(tour.$newSession.dropFirst()) { _ in Task { await start(tour.newSessionText) } }
    }
}
#endif
