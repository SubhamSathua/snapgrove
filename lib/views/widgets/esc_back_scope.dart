import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Intercepts the hardware keyboard `Escape` key across Windows, Web, and
/// Android (with keyboard) to trigger back navigation on pages with a back button.
class EscBackScope extends StatelessWidget {
  final Widget child;
  final VoidCallback? onBack;

  const EscBackScope({
    super.key,
    required this.child,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (onBack != null) {
            onBack!();
          } else {
            Navigator.of(context).maybePop();
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: child,
      ),
    );
  }
}
