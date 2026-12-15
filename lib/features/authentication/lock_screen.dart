import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/widgets.dart';

/// PIN-only lock screen. No names are shown: the PIN identifies the user.
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});
  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  String _pin = '';
  String _msg = '';
  int _len = 0; // PIN length (0 = not known yet on older installs)
  bool _bio = false;
  bool _busy = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = ref.read(svcProvider).settings;
    final bio = await settings.getBool('biometric_enabled');
    final len = await settings.getInt('pin_len');
    if (!mounted) return;
    setState(() {
      _bio = bio;
      _len = len;
    });
    if (bio) _biometric();
  }

  Future<void> _biometric() async {
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported()) return;
      final ok = await auth.authenticate(
        localizedReason: 'Unlock LocalBiz AI',
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
      );
      if (ok) {
        await ref.read(authProvider.notifier).loginOwnerBiometric();
      }
    } catch (_) {
      if (mounted) setState(() => _msg = 'Fingerprint not available. Use your PIN.');
    }
  }

  void _digit(String d) {
    final max = _len > 0 ? _len : 6;
    if (_busy || _pin.length >= max) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _msg = '';
    });
    // sign in automatically as soon as the last digit is typed
    if (_len > 0 && _pin.length == _len) _submit();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_pin.length < 4) {
      setState(() => _msg = 'Enter your 4-digit PIN');
      return;
    }
    setState(() => _busy = true);
    final err = await ref.read(authProvider.notifier).loginWithPin(_pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pin = '';
      if (err == 'wrong') _msg = 'Wrong PIN. Try again.';
      if (err == 'locked') _msg = 'Too many wrong tries. Please wait.';
    });
    if (err == null) {
      // the lock screen disappears; nothing else to do
    } else {
      final len = await ref.read(svcProvider).settings.getInt('pin_len');
      if (mounted) setState(() => _len = len);
    }
    if (err == 'wrong') HapticFeedback.heavyImpact();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final until = auth.lockedUntil;
    final wait = (until != null && until.isAfter(DateTime.now()))
        ? until.difference(DateTime.now()).inSeconds
        : 0;
    return Material(
      color: AppColors.background,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppLogo(size: 84),
                const SizedBox(height: 12),
                const Text('LocalBiz AI',
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.primary)),
                const SizedBox(height: 18),
                const Text('Enter your PIN', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < (_len > 0 ? _len : 6); i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        margin: const EdgeInsets.all(7),
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < _pin.length ? AppColors.primary : Colors.transparent,
                          border: Border.all(color: AppColors.primary, width: 2),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 26,
                  child: Text(
                    wait > 0 ? 'Please wait $wait seconds' : _msg,
                    style: const TextStyle(color: AppColors.error, fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(height: 8),
                _pad(wait > 0),
                if (_bio)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton.icon(
                      onPressed: _biometric,
                      icon: const Icon(Icons.fingerprint, size: 32),
                      label: const Text('Use fingerprint', style: TextStyle(fontSize: 18)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pad(bool disabled) {
    Widget key(String label, {VoidCallback? onTap, IconData? icon, bool primary = false}) =>
        Padding(
          padding: const EdgeInsets.all(6),
          child: SizedBox(
            width: 82,
            height: 68,
            child: ElevatedButton(
              onPressed: disabled || _busy ? null : onTap,
              style: ElevatedButton.styleFrom(
                backgroundColor: primary ? AppColors.primary : Colors.white,
                foregroundColor: primary ? Colors.white : AppColors.text,
                elevation: 1,
                padding: EdgeInsets.zero,
              ),
              child: icon != null
                  ? Icon(icon, size: 28)
                  : Text(label, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
            ),
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9']
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [for (final d in row) key(d, onTap: () => _digit(d))],
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            key('', icon: Icons.backspace_outlined, onTap: () {
              if (_pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
            }),
            key('0', onTap: () => _digit('0')),
           import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/widgets.dart';

/// PIN-only lock screen. No names are shown: the PIN identifies the user.
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});
  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  String _pin = '';
  String _msg = '';
  int _len = 0; // PIN length (0 = not known yet on older installs)
  bool _bio = false;
  bool _busy = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = ref.read(svcProvider).settings;
    final bio = await settings.getBool('biometric_enabled');
    final len = await settings.getInt('pin_len');
    if (!mounted) return;
    setState(() {
      _bio = bio;
      _len = len;
    });
    if (bio) _biometric();
  }

  Future<void> _biometric() async {
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported()) return;
      final ok = await auth.authenticate(
        localizedReason: 'Unlock LocalBiz AI',
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
      );
      if (ok) {
        await ref.read(authProvider.notifier).loginOwnerBiometric();
      }
    } catch (_) {
      if (mounted) setState(() => _msg = 'Fingerprint not available. Use your PIN.');
    }
  }

  void _digit(String d) {
    final max = _len > 0 ? _len : 6;
    if (_busy || _pin.length >= max) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _msg = '';
    });
    // sign in automatically as soon as the last digit is typed
    if (_len > 0 && _pin.length == _len) _submit();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_pin.length < 4) {
      setState(() => _msg = 'Enter your 4-digit PIN');
      return;
    }
    setState(() => _busy = true);
    final err = await ref.read(authProvider.notifier).loginWithPin(_pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pin = '';
      if (err == 'wrong') _msg = 'Wrong PIN. Try again.';
      if (err == 'locked') _msg = 'Too many wrong tries. Please wait.';
    });
    if (err == null) {
      // the lock screen disappears; nothing else to do
    } else {
      final len = await ref.read(svcProvider).settings.getInt('pin_len');
      if (mounted) setState(() => _len = len);
    }
    if (err == 'wrong') HapticFeedback.heavyImpact();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final until = auth.lockedUntil;
    final wait = (until != null && until.isAfter(DateTime.now()))
        ? until.difference(DateTime.now()).inSeconds
        : 0;
    return Material(
      color: AppColors.background,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppLogo(size: 84),
                const SizedBox(height: 12),
                const Text('LocalBiz AI',
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.primary)),
                const SizedBox(height: 18),
                const Text('Enter your PIN', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < (_len > 0 ? _len : 6); i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        margin: const EdgeInsets.all(7),
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < _pin.length ? AppColors.primary : Colors.transparent,
                          border: Border.all(color: AppColors.primary, width: 2),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 26,
                  child: Text(
                    wait > 0 ? 'Please wait $wait seconds' : _msg,
                    style: const TextStyle(color: AppColors.error, fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(height: 8),
                _pad(wait > 0),
                if (_bio)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextButton.icon(
                      onPressed: _biometric,
                      icon: const Icon(Icons.fingerprint, size: 32),
                      label: const Text('Use fingerprint', style: TextStyle(fontSize: 18)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pad(bool disabled) {
    Widget key(String label, {VoidCallback? onTap, IconData? icon, bool primary = false}) =>
        Padding(
          padding: const EdgeInsets.all(6),
          child: SizedBox(
            width: 82,
            height: 68,
            child: ElevatedButton(
              onPressed: disabled || _busy ? null : onTap,
              style: ElevatedButton.styleFrom(
                backgroundColor: primary ? AppColors.primary : Colors.white,
                foregroundColor: primary ? Colors.white : AppColors.text,
                elevation: 1,
                padding: EdgeInsets.zero,
              ),
              child: icon != null
                  ? Icon(icon, size: 28)
                  : Text(label, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
            ),
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9']
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [for (final d in row) key(d, onTap: () => _digit(d))],
          ),
        Row(
          mainAxisSize: MainAxisSize.min,key('0', onTap: () => _digit('0')),
            key('', icon: Icons.check_rounded, primary: true, onTap: _submit),
          ],
        ),
      ],
    );
  }
}
          ],
        ),
      ],
    );
  }
}
