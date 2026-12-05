/// Chat with lectures is on (#144). Build with `--dart-define=CHAT=false` to
/// hide the "Ask" buttons, e.g. if the worker's chat is unavailable.
const bool chatEnabled = bool.fromEnvironment('CHAT', defaultValue: true);
