import 'language.dart';

import 'dart:convert';

import 'session.dart';
export 'session.dart' show vault, sessionKey;

import 'package:material_ui/material_ui.dart';

import 'bamdude.dart';
import 'live.dart';
import 'alerts.dart';
import 'main.dart' show Farm, mint, amber, dim;

const defaultUrl = String.fromEnvironment('FARM_URL');

class Connect extends StatefulWidget {
  const Connect({super.key});
  @override
  State<Connect> createState() => _ConnectState();
}

class _ConnectState extends State<Connect> {
  final address = TextEditingController(text: defaultUrl),
      user = TextEditingController(),
      secret = TextEditingController(),
      code = TextEditingController();
  bool apiKey = false, trust = false, busy = true, remember = true;
  String? error, ticket;
  List<String> methods = [];
  String method = 'totp';
  BamDude? live;
  bool confirmNetwork = false;
  int interval = 20;
  bool get http => address.text.trim().toLowerCase().startsWith('http://');
  @override
  void initState() {
    super.initState();
    restore();
  }

  @override
  void dispose() {
    live?.close();
    for (final c in [address, user, secret, code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> restore() async {
    try {
      final s = await restoreSession();
      if (!mounted) return;
      if (s == null) {
        await clearAndroid();
        return;
      }
      address.text = s['server'];
      interval = s['interval'] as int;
      trust = s['trust'] == true;
      live = BamDude(address.text, trustLan: trust)
        ..access = s['access']
        ..key = s['key']
        ..refresh = s['refresh'];
      bindSession(live!, s['id']);
      savedInterval = interval;
      await prepareAlerts(s['id'], restoring: true);
      apiKey = live!.key.isNotEmpty;
      confirmNetwork = http;
    } catch (_) {
      live?.close();
      live = null;
      error = tr.msgCouldNotRestoreSessionSignInAgain;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  int? savedInterval;
  Future<void> store(BamDude api) async {
    await api.retrySessionWrite?.call();
    if (!remember || savedInterval == interval) return;
    final seconds = interval;
    await withSessionLock(() async {
      final saved = await readSession();
      if (saved == null || saved['id'] != api.sessionId) throw changed;
      saved['interval'] = seconds;
      await vault.write(key: sessionKey, value: jsonEncode(saved));
      savedInterval = seconds;
    });
  }

  Future<void> startSession(BamDude api) async {
    final id = newSessionId();
    api.sessionId = id;
    await prepareAlerts(id);
    if (!remember) {
      await forgetSession();
      return;
    }
    await withSessionLock(
      () => vault.write(
        key: sessionKey,
        value: jsonEncode({
          'id': id,
          'server': api.server.origin,
          'key': api.key,
          'access': api.access,
          'refresh': api.refresh,
          'interval': interval,
          'trust': trust,
        }),
      ),
    );
    savedInterval = interval;
    bindSession(api, id);
  }

  Future<void> signIn() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    BamDude? api;
    try {
      api = BamDude(address.text, trustLan: trust);
      if (apiKey) {
        api.key = secret.text.trim();
        if (api.key.isEmpty) throw FarmError(tr.msgEnterYourAPIKey);
      } else {
        if (ticket == null &&
            (user.text.trim().isEmpty || secret.text.isEmpty)) {
          throw FarmError(tr.msgEnterYourUsernameAndPassword);
        }
        final reply = await api.login(
          ticket == null
              ? {
                  'username': user.text.trim(),
                  'password': secret.text,
                  'remember_me': remember,
                }
              : {
                  'pre_auth_token': ticket,
                  'method': method,
                  'code': code.text.trim(),
                  'remember_me': remember,
                },
          second: ticket != null,
        );
        if (reply['requires_2fa'] == true) {
          ticket = reply['pre_auth_token'] as String;
          methods = (reply['two_fa_methods'] as List)
              .cast<String>()
              .where((v) => ['totp', 'email', 'backup'].contains(v))
              .toList();
          if (!methods.contains('backup')) methods.add('backup');
          method = methods.first;
          secret.clear();
          return;
        }
      }
      final ids = await api.printers();
      if (ids.isEmpty) {
        throw FarmError(tr.msgNoPrintersAvailableCheckPermissions);
      }
      if (!mounted) return;
      await startSession(api);
      if (!mounted) return;
      live = api;
      secret.clear();
      code.clear();
      ticket = null;
    } catch (e) {
      error = explain(e);
    } finally {
      if (live != api) api?.close();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> disconnect() async {
    final old = live!;
    setState(() {
      live = null;
      busy = true;
      error = null;
      trust = false;
      savedInterval = null;
    });
    try {
      await forgetSession();
      await clearAndroid();
    } catch (_) {
      error = tr.msgCouldNotRemoveTheLocalSessionClear;
    }
    try {
      await old.logout().timeout(const Duration(seconds: 3));
    } catch (_) {
      error ??= tr.msgSignedOutLocallyServerSignOutUnconfirmed;
    } finally {
      old.close();
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Localizations.localeOf(context);
    if (live != null && confirmNetwork) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.layers_rounded, size: 44, color: mint),
                  const SizedBox(height: 12),
                  const Text(
                    'BamDude',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 28),
                  ),
                  Text(live!.server.origin),
                  const SizedBox(height: 16),
                  Text(
                    tr.msgSavedHTTPSessionContinueOnlyOnA,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => setState(() => confirmNetwork = false),
                    child: Text(tr.msgTrustNetworkAndSignIn),
                  ),
                  TextButton(
                    onPressed: () async {
                      live?.close();
                      setState(() {
                        live = null;
                        confirmNetwork = false;
                        trust = false;
                        savedInterval = null;
                        busy = true;
                      });
                      try {
                        await forgetSession();
                        await clearAndroid();
                      } catch (_) {
                        error = tr.msgCouldNotDeleteSessionClearAppData;
                      } finally {
                        if (mounted) setState(() => busy = false);
                      }
                    },
                    child: Text(tr.msgForgetSessionOnThisDevice),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (live != null) {
      return LiveFarm(
        api: live!,
        interval: interval,
        save: store,
        disconnect: disconnect,
        onInterval: (seconds) {
          setState(() => interval = seconds);
        },
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 450),
              child: AbsorbPointer(
                absorbing: busy,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.layers_rounded, color: mint, size: 33),
                        SizedBox(width: 9),
                        Text(
                          'BamDude',
                          style: TextStyle(
                            fontSize: 27,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const LanguageMenu(),
                    const SizedBox(height: 10),
                    Text(
                      ticket == null ? tr.msgConnectToFarm : tr.msgVerifySignIn,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 20,
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (ticket == null) ...[
                      TextField(
                        controller: address,
                        autocorrect: false,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: tr.msgServerAddress,
                          hintText: 'https://farm.example',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {
                          trust = false;
                          secret.clear();
                          ticket = null;
                          code.clear();
                          error = null;
                        }),
                      ),
                      if (http)
                        CheckboxListTile(
                          value: trust,
                          onChanged: (v) => setState(() => trust = v == true),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            tr.msgITrustThisNetwork,
                            style: TextStyle(color: amber),
                          ),
                          subtitle: Text(
                            tr.msgHTTPSendsCredentialsUnencryptedUseOnlyYour,
                          ),
                        ),
                      const SizedBox(height: 14),
                      SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: false,
                            label: Text(tr.msgAccount),
                          ),
                          ButtonSegment(value: true, label: Text(tr.msgAPIKey)),
                        ],
                        selected: {apiKey},
                        onSelectionChanged: (v) => setState(() {
                          apiKey = v.first;
                          secret.clear();
                          error = null;
                        }),
                      ),
                      if (!apiKey)
                        TextField(
                          controller: user,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: tr.msgUsername,
                          ),
                          textInputAction: TextInputAction.next,
                        ),
                      TextField(
                        controller: secret,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: apiKey ? tr.msgAPIKey : tr.msgPassword,
                        ),
                        onSubmitted: (_) => signIn(),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: remember,
                        onChanged: (v) => setState(() => remember = v),
                        title: Text(tr.msgRememberMe),
                      ),
                    ] else ...[
                      DropdownButton<String>(
                        value: method,
                        items: [
                          for (final m in methods)
                            DropdownMenuItem(
                              value: m,
                              child: Text(m.toUpperCase()),
                            ),
                        ],
                        onChanged: (v) => setState(() => method = v!),
                      ),
                      TextField(
                        controller: code,
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: tr.msgVerificationCode,
                        ),
                        onSubmitted: (_) => signIn(),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          ticket = null;
                          code.clear();
                          error = null;
                        }),
                        child: Text(tr.msgBack),
                      ),
                    ],
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          error!,
                          style: const TextStyle(color: amber),
                        ),
                      ),
                    FilledButton(
                      onPressed: busy || http && !trust ? null : signIn,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 52),
                      ),
                      child: Text(busy ? tr.msgConnecting : tr.msgSignIn),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const Farm()),
                      ),
                      child: Text(
                        tr.msgExploreDemo,
                        style: TextStyle(color: dim),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
