/// Chat with lectures is built (screen, route, worker endpoint) but not shown in
/// the app for now: the demo focuses on the core flow (#134). Build with
/// `--dart-define=CHAT=true` to show the "Ask" buttons again.
const bool chatEnabled = bool.fromEnvironment('CHAT');
