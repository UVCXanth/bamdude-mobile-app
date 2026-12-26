import 'language.dart';

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import 'main.dart' show mint, amber;

typedef TagTarget = ({int id, String type});
String tagUri(Uri origin, String type, int id) =>
    origin.resolve('/$type/$id').toString();

TagTarget? tagTarget(Uri server, String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.scheme != server.scheme ||
      uri.origin != server.origin ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final parts = uri.pathSegments;
  if (parts.length != 2 || !['printers', 'projects'].contains(parts.first)) {
    return null;
  }
  final id = int.tryParse(parts.last);
  if (id == null ||
      id <= 0 ||
      id > 9007199254740991 ||
      tagUri(server, parts.first, id) != raw) {
    return null;
  }
  return (id: id, type: parts.first);
}

Future<void> showTag(
  BuildContext context,
  Uri server,
  String type,
  int id,
  String title,
) {
  final url = tagUri(server, type, id);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            Container(
              width: 260,
              margin: const EdgeInsets.symmetric(vertical: 16),
              padding: const EdgeInsets.all(20),
              color: Colors.white,
              child: PrettyQrView.data(data: url),
            ),
            SelectableText(url, style: const TextStyle(color: mint)),
            const SizedBox(height: 8),
            Text(tr.msgForThisFarmOnlyScanInThe),
          ],
        ),
      ),
    ),
  );
}

class LabelReader extends StatefulWidget {
  const LabelReader(this.server, {super.key});
  final Uri server;
  @override
  State<LabelReader> createState() => _LabelReaderState();
}

class _LabelReaderState extends State<LabelReader> {
  bool closed = false, nfc = false, busy = false;
  String? error;
  void accept(String? raw) {
    if (!mounted || closed || ModalRoute.of(context)?.isCurrent != true) return;
    final target = tagTarget(widget.server, raw ?? '');
    if (target == null) {
      if (error == null) {
        setState(() => error = tr.msgUseAPrinterOrOrderLabelFrom);
      }
      return;
    }
    closed = true;
    Navigator.pop(context, target);
  }

  Future<void> stop() async {
    try {
      await NfcManager.instance.stopSession();
    } catch (_) {}
  }

  @override
  void dispose() {
    closed = true;
    if (nfc || busy) stop();
    super.dispose();
  }

  Future<void> switchReader() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (nfc) {
        await stop();
        nfc = false;
        return;
      }
      final m = NfcManager.instance;
      if (await m.checkAvailability() != NfcAvailability.enabled || !mounted) {
        throw StateError('NFC');
      }
      await m.startSession(
        pollingOptions: {
          NfcPollingOption.iso14443,
          NfcPollingOption.iso15693,
          NfcPollingOption.iso18092,
        },
        onDiscovered: (tag) {
          if (!mounted || !nfc) return;
          // Only a single NDEF URI with an uncompressed or HTTP(S) prefix is allowed.
          final records = NdefAndroid.from(tag)?.cachedNdefMessage?.records;
          final r = records?.length == 1 ? records!.first : null;
          final bytes = r?.payload;
          if (r == null ||
              r.type.length != 1 ||
              r.type.single != 0x55 ||
              bytes == null ||
              bytes.isEmpty) {
            accept(null);
            return;
          }
          final prefix = const {
            0: '',
            3: 'http://',
            4: 'https://',
          }[bytes.first];
          accept(
            prefix == null
                ? null
                : prefix +
                      utf8.decode(bytes.skip(1).toList(), allowMalformed: true),
          );
        },
      );
      if (!mounted) {
        await stop();
        return;
      }
      nfc = true;
    } catch (_) {
      error = tr.msgNFCUnavailableCheckAndroidSettings;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(nfc ? tr.msgReadNFC : tr.msgScanQR)),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: nfc
                ? const Center(child: Icon(Icons.nfc, size: 100, color: mint))
                : MobileScanner(
                    onDetect: (capture) {
                      for (final b in capture.barcodes) {
                        accept(b.rawValue);
                      }
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              error ??
                  (nfc
                      ? tr.msgHoldThePhoneNearTheTag
                      : tr.msgScanThePrinterOrOrderQRCode),
              style: TextStyle(color: error == null ? mint : amber),
            ),
          ),
          if (Platform.isAndroid)
            OutlinedButton(
              onPressed: busy ? null : switchReader,
              child: Text(nfc ? tr.msgScanQR219 : tr.msgReadNFC220),
            ),
        ],
      ),
    ),
  );
}
