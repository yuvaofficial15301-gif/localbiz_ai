import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/languages.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/widgets.dart';
import '../billing/receipt_screen.dart';

void openAssistant(BuildContext context, {bool autoListen = false}) {
  Navigator.of(context).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => AssistantScreen(autoListen: autoListen),
  ));
}

class AssistantScreen extends ConsumerStatefulWidget {
  final bool autoListen;
  const AssistantScreen({super.key, this.autoListen = false});
  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  String _voiceNote = '';
  bool _askingConsent = false;

  // ---- one voice "session" = the user tapped the mic once. It keeps
  // listening (restarting the phone's recogniser when it stops early) until
  // the user speaks a full sentence, taps stop, or ~25 seconds pass.
  bool _session = false;
  bool _onDevice = true;
  bool _restarting = false;
  int _restarts = 0;
  DateTime _sessionStart = DateTime.now();
  String _lastText = '';
  List<String> _lastAlts = const [];
  String? _locale;
  Lang? _lang;
  double _level = 0;

  @override
  void initState() {
    super.initState();
    if (widget.autoListen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toggleMic());
    }
  }

  @override
  void dispose() {
    _session = false;
    _text.dispose();
    _scroll.dispose();
    final v = ref.read(svcProvider).voice;
    v.cancelListening();
    super.dispose();
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Lang _speechLang(String? override) {
    if (override != null && override.isNotEmpty) return Languages.byCode(override);
    return Languages.byCode(ref.read(langProvider));
  }

  List<String> _candidates() {
    final out = <String>[];
    for (final c in [_lastText, ..._lastAlts]) {
      final t = c.trim();
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }
    return out;
  }

  /// Starts recognition only because the user tapped the mic.
  Future<void> _toggleMic() async {
    final svc = ref.read(svcProvider);
    if (_session) {
      await _finish(submit: true);
      return;
    }
    await svc.voice.stopSpeaking();
    _onDevice = await svc.settings.getBool('voice_offline_only', def: true);
    final override = await svc.settings.get('speech_locale');
    _lang = _speechLang(override);
    final ok = await svc.voice.init();
    if (!ok) {
      setState(() => _voiceNote =
          'Speech recognition is not available on this phone. You can type your command instead.');
      return;
    }
    var locale = await svc.voice.resolveLocale(_lang!.speechLocale);
    locale ??= await svc.voice.resolveLocale('en_US');
    if (locale == null) {
      setState(() => _voiceNote =
          '${_lang!.name} speech is not available on this phone. Type your command, or pick another speaking language in Settings → Voice.');
      return;
    }
    _locale = locale;
    _session = true;
    _restarts = 0;
    _lastText = '';
    _lastAlts = const [];
    _sessionStart = DateTime.now();
    setState(() => _voiceNote = '');
    await _listenOnce();
  }

  Future<void> _listenOnce() async {
    if (!_session || !mounted) return;
    final ctl = ref.read(assistantProvider.notifier);
    final svc = ref.read(svcProvider);
    svc.voice.onError = (e) => _onVoiceError(e);
    svc.voice.onStatus = (s) {
      if (s == 'done' || s == 'notListening') _onEnded();
    };
    ctl.setListening(true);
    final started = await svc.voice.listen(
      localeId: _locale!,
      onDeviceOnly: _onDevice,
      onLevel: (l) {
        if (!mounted) return;
        final v = ((l + 2) / 12).clamp(0.0, 1.0).toDouble();
        setState(() => _level = v);
      },
      onResult: (text, isFinal, alts) {
        if (!mounted || !_session) return;
        _lastText = text;
        _lastAlts = alts;
        ctl.setPartial(text);
        if (isFinal && text.trim().isNotEmpty) {
          _finish(submit: true);
        }
      },
    );
    if (!started) {
      await _finish(submit: false);
      if (mounted) {
        setState(() => _voiceNote = 'Could not start the microphone. Please type your command.');
      }
    }
  }

  /// Ends the session. If words were heard but never marked "final" by the
  /// phone, they are still used (this was the cause of lost commands).
  Future<void> _finish({required bool submit}) async {
    if (!_session) return;
    _session = false;
    final ctl = ref.read(assistantProvider.notifier);
    final svc = ref.read(svcProvider);
    await svc.voice.stopListening();
    if (mounted) setState(() => _level = 0);
    ctl.setListening(false);
    if (submit && _lastText.trim().isNotEmpty) {
      final c = _candidates();
      _lastText = '';
      _lastAlts = const [];
      ctl.submitVoice(c);
    } else {
      ctl.setPartial('');
    }
  }

  Future<void> _onEnded() async {
    if (!_session || !mounted) return;
    if (_lastText.trim().isNotEmpty) {
      await _finish(submit: true);
      return;
    }
    await _restartOrGiveUp();
  }

  Future<void> _restartOrGiveUp() async {
    if (!_session || !mounted || _restarting) return;
    final elapsed = DateTime.now().difference(_sessionStart).inSeconds;
    if (elapsed < 25 && _restarts < 5) {
      _restarting = true;
      _restarts++;
      await Future.delayed(const Duration(milliseconds: 350));
      _restarting = false;
      if (_session && mounted && !ref.read(svcProvider).voice.isListening) {
        await _listenOnce();
      }
    } else {
      await _finish(submit: false);
      if (mounted) {
        setState(() => _voiceNote =
            'I could not hear you. Move closer to the phone, tap the mic and speak again, or type below.');
      }
    }
  }

  Future<void> _onVoiceError(String e) async {
    if (!mounted || !_session) return;
    if (e == 'error_no_match' || e == 'error_speech_timeout') {
      if (_lastText.trim().isNotEmpty) {
        await _finish(submit: true);
      } else {
        await _restartOrGiveUp();
      }
      return;
    }
    if (e == 'error_permission') {
      await _finish(submit: false);
      if (mounted) {
        setState(() => _voiceNote =
            'Microphone permission is off. Turn it on in Android Settings → Apps → LocalBiz AI → Permissions.');
      }
      return;
    }
    final languageProblem = e == 'error_language_unavailable' ||
        e == 'error_language_not_supported' ||
        e.contains('language');
    if (_onDevice && languageProblem && !_askingConsent) {
      _askingConsent = true;
      final lang = _lang ?? Languages.byCode(ref.read(langProvider));
      final allow = await askConfirm(
        context,
        'Offline speech is not installed',
        'The offline ${lang.name} speech pack is not installed on this phone.\n\n'
        'Option 1: install it in Android Settings → Google → Voice → Offline speech recognition.\n\n'
        'Option 2: use online speech recognition just this once. Your voice is then processed by '
        "Google's speech service. Your shop data is never sent.",
        ok: 'Use online once',
        cancel: 'Not now',
      );
      _askingConsent = false;
      if (allow && mounted && _session) {
        _onDevice = false;
        await _listenOnce();
      } else {
        await _finish(submit: false);
        if (mounted) {
          setState(() => _voiceNote = 'Voice is off for now. You can type your command below.');
        }
      }
      return;
    }
    await _finish(submit: false);
    if (mounted) {
      setState(() => _voiceNote = 'Voice problem ($e). Please try again, or type your command.');
    }
  }

  Future<void> _confirm() async {
    await ref.read(assistantProvider.notifier).confirm();
    await _maybePin();
  }

  Future<void> _maybePin() async {
    final st = ref.read(assistantProvider);
    if (st.needsPin && mounted) {
      final pin = await askPin(context, title: 'Owner PIN');
      final ctl = ref.read(assistantProvider.notifier);
      if (pin == null) {
        ctl.cancel();
      } else {
        await ctl.confirm(pin: pin);
        await _maybePin();
      }
    }
  }

  void _send(String text) {
    if (text.trim().isEmpty) return;
    ref.read(assistantProvider.notifier).submit(text);
    _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(assistantProvider);
    ref.listen(assistantProvider.select((s) => s.messages.length), (_, __) => _scrollDown());
    final lang = ref.watch(langProvider);
    final chips = <List<String>>[
      [tr(ref, 'low_stock'), 'show low stock products'],
      [tr(ref, 'chip_stock'), 'total stock'],
      [tr(ref, 'today_sales'), 'today sales'],
      [tr(ref, 'chip_bill'), 'bill complete'],
      [tr(ref, 'bills'), "show today's bills"],
    ];
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
            icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
        title: Text(tr(ref, 'nav_assistant')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Chip(
              label: Text(Languages.byCode(lang).native, style: const TextStyle(fontSize: 13)),
              visualDensity: VisualDensity.compact,
              backgroundColor: const Color(0xFFE8F5E9),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: st.messages.isEmpty
                ? _intro()
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    itemCount: st.messages.length,
                    itemBuilder: (c, i) {
                      final m = st.messages[i];
                      return Align(
                        alignment: m.fromUser ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          constraints: BoxConstraints(
                              maxWidth: MediaQuery.of(context).size.width * 0.8),
                          decoration: BoxDecoration(
                            color: m.fromUser ? AppColors.primary : Colors.white,
                            border: m.fromUser ? null : Border.all(color: AppColors.border),
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(14),
                              topRight: const Radius.circular(14),
                              bottomLeft: Radius.circular(m.fromUser ? 14 : 3),
                              bottomRight: Radius.circular(m.fromUser ? 3 : 14),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(m.text,
                                  style: TextStyle(
                                      fontSize: 16,
                                      height: 1.35,
                                      color: m.fromUser ? Colors.white : AppColors.text)),
                              if (m.ai)
                                const Padding(
                                  padding: EdgeInsets.only(top: 6),
                                  child: Pill('Understood by AI', color: AppColors.primary),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (st.listening || st.busy || st.partial.isNotEmpty || _voiceNote.isNotEmpty)
            Container(
              width: double.infinity,
              color: AppColors.tint,
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (st.listening)
                    Row(children: [
                      const Icon(Icons.graphic_eq, color: AppColors.primary),
                      const SizedBox(width: 10),
                      Text(tr(ref, 'listening'),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(width: 14),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: _level,
                            minHeight: 6,
                            backgroundColor: Colors.white,
                          ),
                        ),
                      ),
                    ]),
                  if (st.busy && !st.listening)
                    Row(children: [
                      const SizedBox(
                          width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 10),
                      Text(tr(ref, 'processing'), style: const TextStyle(fontSize: 17)),
                    ]),
                  if (st.partial.isNotEmpty)
                    Text('“${st.partial}”',
                        style: const TextStyle(fontSize: 18, fontStyle: FontStyle.italic)),
                  if (_voiceNote.isNotEmpty)
                    Text(_voiceNote,
                        style: const TextStyle(color: AppColors.error, fontSize: 15, height: 1.3)),
                ],
              ),
            ),
          if (st.pending != null)
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: BigButton(tr(ref, 'cancel'),
                        icon: Icons.close,
                        outlined: true,
                        onPressed: st.busy ? null : () => ref.read(assistantProvider.notifier).cancel()),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: BigButton(tr(ref, 'confirm'),
                        icon: Icons.check, onPressed: st.busy ? null : _confirm),
                  ),
                ],
              ),
            ),
          if (st.lastBillId != null)
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: BigButton('Open receipt',
                  icon: Icons.receipt_long,
                  outlined: true,
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ReceiptScreen(billId: st.lastBillId!)))),
            ),
          if (MediaQuery.of(context).viewInsets.bottom == 0)
          Container(
            color: Colors.white,
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
              children: [
                for (final c in chips)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ActionChip(
                      label: Text(c[0]),
                      backgroundColor: AppColors.tint,
                      side: BorderSide.none,
                      onPressed: () => _send(c[1]),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    textInputAction: TextInputAction.send,
                    maxLines: 1,
                    decoration: InputDecoration(
                      hintText: tr(ref, 'type_hint'),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    ),
                    style: const TextStyle(fontSize: 18),
                    onSubmitted: _send,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: () => _send(_text.text),
                  icon: const Icon(Icons.send),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 64,
                  height: 64,
                  child: FloatingActionButton(
                    heroTag: 'mic_in_assistant',
                    backgroundColor: st.listening ? AppColors.error : AppColors.primary,
                    foregroundColor: Colors.white,
                    onPressed: _toggleMic,
                    child: Icon(st.listening ? Icons.stop : Icons.mic, size: 32),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _intro() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 16),
        const Center(child: AppLogo(size: 72)),
        const SizedBox(height: 16),
        Text(tr(ref, 'talk_title'),
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('Tap the green mic and speak, or type below.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: AppColors.muted)),
        const SizedBox(height: 20),
        const Text('Examples', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 6),
        for (final e in const [
          'Rice price enna?',
          'Arisi 5 kilo add pannu',
          'Sugar stock evlo?',
          'Rice retail price 65 rupees change pannu',
          'Bill complete pannu',
          'Add salt. Retail price 22 rupees. Unit kilogram.',
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _send(e),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    const Icon(Icons.north_east, size: 18, color: AppColors.primary),
                    const SizedBox(width: 10),
                    Expanded(child: Text(e, style: const TextStyle(fontSize: 16))),
                  ]),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
