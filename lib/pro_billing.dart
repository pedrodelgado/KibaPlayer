import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'settings.dart';

class _BillingState {
  const _BillingState({this.pro = false, this.price, this.busy = false, this.pending = false, this.message});

  factory _BillingState.fromEvent(Map<Object?, Object?> event) => _BillingState(
        pro: event['pro'] == true,
        price: event['price'] as String?,
        busy: event['busy'] == true,
        pending: event['pending'] == true,
        message: event['message'] as String?,
      );

  final bool pro;
  final String? price;
  final bool busy;
  final bool pending;
  final String? message;
}

class ProBilling {
  ProBilling._();

  static const _methods = MethodChannel('kibaplayer/billing');
  static const _events = EventChannel('kibaplayer/billing/events');
  static final _state = ValueNotifier(const _BillingState(busy: true));
  static StreamSubscription<dynamic>? _subscription;

  static bool get hasPro => !kStoreBuild || _state.value.pro;

  static void start() {
    if (!kStoreBuild) return;
    _subscription ??= _events.receiveBroadcastStream().listen(
      (event) => _state.value = _BillingState.fromEvent(event as Map<Object?, Object?>),
      onError: (Object _) => _showUnavailable(),
    );
  }

  static void _showUnavailable() {
    _state.value = _BillingState(
      pro: _state.value.pro,
      message: 'Google Play billing is unavailable.',
    );
  }

  static Future<void> _send(String method) async {
    try {
      await _methods.invokeMethod<void>(method);
    } on PlatformException {
      _showUnavailable();
    } on MissingPluginException {
      _showUnavailable();
    }
  }

  /// Returns after purchase or restoration, so the selected feature can open immediately.
  static Future<bool> requirePro(BuildContext context) async {
    if (hasPro) return true;
    start();
    await showDialog<void>(context: context, builder: (_) => const _UpgradeDialog());
    return _state.value.pro;
  }
}

class _UpgradeDialog extends StatefulWidget {
  const _UpgradeDialog();

  @override
  State<_UpgradeDialog> createState() => _UpgradeDialogState();
}

class _UpgradeDialogState extends State<_UpgradeDialog> {
  @override
  void initState() {
    super.initState();
    ProBilling._state.addListener(_onBillingChanged);
    _onBillingChanged();
  }

  @override
  void dispose() {
    ProBilling._state.removeListener(_onBillingChanged);
    super.dispose();
  }

  void _onBillingChanged() {
    if (!ProBilling._state.value.pro) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: ProBilling._state,
        builder: (context, state, _) {
          final price = state.price;
          final message = state.pending
              ? 'Google Play is waiting for payment or approval.'
              : state.busy
                  ? 'Checking with Google Play…'
                  : state.message ?? (price == null ? 'The upgrade is currently unavailable.' : null);
          return AlertDialog(
            title: const Text('KibaPlayer Pro'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Unlock online subtitle search and OpenSubtitles sign-in with a one-time purchase.'),
                if (message != null) ...[const SizedBox(height: 12), Text(message)],
              ],
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
              TextButton(
                onPressed: state.busy ? null : () => ProBilling._send('restore'),
                child: const Text('Restore purchase'),
              ),
              FilledButton(
                onPressed: price == null || state.busy || state.pending || state.pro
                    ? null
                    : () => ProBilling._send('buy'),
                child: Text(price == null ? 'Unlock Pro' : 'Unlock Pro · $price'),
              ),
            ],
          );
        },
      );
}
