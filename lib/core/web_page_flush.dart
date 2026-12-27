import 'web_page_flush_stub.dart'
    if (dart.library.js_interop) 'web_page_flush_web.dart';

/// Signature for a cleanup callback returned by [registerWebPageFlushCallback].
typedef WebPageFlushUnregister = void Function();

/// Registers a callback invoked immediately when the browser tab is hidden or
/// unloaded (`pagehide` / `visibilitychange` -> `hidden`). On native platforms
/// this is a safe no-op returning an empty unregister callback.
///
/// Crucial for iOS Safari & PWA where switching apps or locking the screen can
/// suspend JavaScript timers and Web Workers without calling Flutter `dispose`.
WebPageFlushUnregister registerWebPageFlushCallback(void Function() onFlush) =>
    registerWebPageFlushCallbackImpl(onFlush);
