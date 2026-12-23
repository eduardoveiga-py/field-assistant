import 'dart:js_interop';

import 'package:web/web.dart' as web;

void Function() registerWebPageFlushCallbackImpl(void Function() onFlush) {
  void handleVisibility(web.Event _) {
    if (web.document.visibilityState == 'hidden') {
      onFlush();
    }
  }

  void handlePageHide(web.Event _) {
    onFlush();
  }

  final visListener = handleVisibility.toJS;
  final hideListener = handlePageHide.toJS;

  web.document.addEventListener('visibilitychange', visListener);
  web.window.addEventListener('pagehide', hideListener);

  return () {
    web.document.removeEventListener('visibilitychange', visListener);
    web.window.removeEventListener('pagehide', hideListener);
  };
}
