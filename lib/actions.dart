import 'language.dart';

import 'package:material_ui/material_ui.dart';

import 'bamdude.dart';
import 'main.dart' show panel, dim, mint;

Future<bool> perform(
  BuildContext context,
  String title,
  String text,
  Future<String?> Function(Active) run, {
  bool danger = false,
  void Function(Object)? onFailure,
  ValueNotifier<int>? countdown,
}) async {
  var busy = false;
  Future<dynamic>? dismissed;
  String? message;
  final sent = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      dismissed ??= ModalRoute.of(ctx)!.completed;
      return StatefulBuilder(
        builder: (ctx, update) => PopScope(
          canPop: !busy,
          child: AlertDialog(
            backgroundColor: panel,
            title: Text(title),
            scrollable: true,
            content: !busy || countdown == null
                ? Text(text)
                : ValueListenableBuilder<int>(
                    valueListenable: countdown,
                    builder: (_, seconds, _) => seconds <= 0
                        ? Text(text)
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(tr.issueWait('$seconds')),
                              TextButton(
                                onPressed: () => countdown.value = -1,
                                child: Text(tr.issueStop),
                              ),
                            ],
                          ),
                  ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: Text(tr.msgBack),
              ),
              FilledButton(
                style: danger
                    ? FilledButton.styleFrom(
                        backgroundColor: const Color(0xfffb9992),
                      )
                    : null,
                onPressed: busy
                    ? null
                    : () async {
                        update(() => busy = true);
                        bool active() =>
                            ctx.mounted &&
                            context.mounted &&
                            ModalRoute.of(ctx)!.isCurrent &&
                            WidgetsBinding.instance.lifecycleState ==
                                AppLifecycleState.resumed;
                        var success = false;
                        try {
                          message = await run(active) ?? tr.msgRequestAccepted;
                          success = true;
                        } catch (e) {
                          onFailure?.call(e);
                          message = explain(e);
                        }
                        if (ctx.mounted) Navigator.pop(ctx, success);
                      },
                child: Text(busy ? tr.msgPleaseWait : tr.msgConfirm),
              ),
            ],
          ),
        ),
      );
    },
  );
  // The dialog can still build during its exit animation.
  if (countdown != null) dismissed?.whenComplete(countdown.dispose);
  if (context.mounted && message != null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message!), duration: const Duration(seconds: 5)),
      );
  }
  return sent == true;
}

Widget tool(String title, IconData icon, VoidCallback? tap, {Color? color}) =>
    IconButton(
      tooltip: title,
      onPressed: tap,
      icon: Icon(icon, size: 22),
      color: color ?? mint,
    );
Widget problem(Object e, VoidCallback retry) => Center(
  child: Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          explain(e),
          textAlign: TextAlign.center,
          style: const TextStyle(color: dim),
        ),
        TextButton(onPressed: retry, child: Text(tr.msgRetry)),
      ],
    ),
  ),
);
String detailsLine(Json item) {
  final seconds = item['print_time_seconds'],
      grams = item['filament_used_grams'];
  return [
    item['sliced_for_model'] ?? item['target_model'],
    if (seconds is num && seconds > 0)
      tr.msgMin(((seconds / 60).ceil()).toString()),
    if (grams is num && grams > 0) tr.msgG((grams.ceil()).toString()),
    item['filament_type'],
  ].nonNulls.join(' · ');
}
