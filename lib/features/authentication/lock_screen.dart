
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/widgets.dart';

/// PIN-only lock screen.
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  String _pin = '';
  String _msg = '';
  int _len = 0;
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
    if (_busy) return;

    try {
      final auth = LocalAuthentication();

      if (!await auth.isDeviceSupported()) return;

      final ok = await auth.authenticate(
        localizedReason: 'Unlock LocalBiz AI',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );

      if (ok) {
        await ref.read(authProvider.notifier).loginOwnerBiometric();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _msg = 'Fingerprint not available. Use your PIN.';
        });
      }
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

    // Automatically verify after the final digit.
    if (_pin.length == max) {
      _submit();
    }
  }

  Future<void> _submit() async {
    if (_busy) return;

    if (_pin.length < 4) {
      setState(() {
        _msg = 'Enter your PIN';
      });
      return;
    }

    setState(() {
      _busy = true;
    });

    final err =
        await ref.read(authProvider.notifier).loginWithPin(_pin);

    if (!mounted) return;

    setState(() {
      _busy = false;
      _pin = '';

      if (err == 'wrong') {
        _msg = 'Wrong PIN. Try again.';
      } else if (err == 'locked') {
        _msg = 'Too many wrong tries. Please wait.';
      }
    });

    if (err != null) {
      final len =
          await ref.read(svcProvider).settings.getInt('pin_len');

      if (mounted) {
        setState(() {
          _len = len;
        });
      }
    }

    if (err == 'wrong') {
      HapticFeedback.heavyImpact();
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final until = auth.lockedUntil;

    final wait = (until != null && until.isAfter(DateTime.now()))
        ? until.difference(DateTime.now()).inSeconds
        : 0;

    final pinLength = _len > 0 ? _len : 6;

    return Material(
      color: AppColors.background,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 28,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Existing application logo.
                  const AppLogo(size: 84),

                  const SizedBox(height: 16),

                  // Application name.
                  const Text(
                    'LocalBiz AI',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: AppColors.primary,
                    ),
                  ),

                  const SizedBox(height: 8),

                  Text(
                    'Welcome back',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: AppColors.text.withOpacity(0.65),
                    ),
                  ),

                  const SizedBox(height: 36),

                  // PIN heading.
                  const Text(
                    'Enter your PIN',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),

                  const SizedBox(height: 8),

                  Text(
                    'Enter your security code to continue',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.text.withOpacity(0.6),
                    ),
                  ),

                  const SizedBox(height: 28),

                  // Animated PIN indicators.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < pinLength; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOut,
                          margin: const EdgeInsets.symmetric(
                            horizontal: 8,
                          ),
                          width: 17,
                          height: 17,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i < _pin.length
                                ? AppColors.primary
                                : Colors.transparent,
                            border: Border.all(
                              color: AppColors.primary.withOpacity(
                                i < _pin.length ? 1 : 0.5,
                              ),
                              width: 1.8,
                            ),
                          ),
                        ),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // Status message.
                  SizedBox(
                    height: 25,
                    child: Center(
                      child: Text(
                        wait > 0
                            ? 'Please wait $wait seconds'
                            : _busy
                                ? 'Verifying PIN...'
                                : _msg,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.error,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Numeric keypad.
                  _pad(wait > 0),

                  // Fingerprint authentication.
                  if (_bio) ...[
                    const SizedBox(height: 22),

                    TextButton.icon(
                      onPressed: _busy ? null : _biometric,
                      icon: const Icon(
                        Icons.fingerprint_rounded,
                        size: 27,
                      ),
                      label: const Text(
                        'Use fingerprint',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 24),

                  // Security footer.
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 14,
                        color: AppColors.text.withOpacity(0.5),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'Your data is protected',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: AppColors.text.withOpacity(0.55),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Numeric keypad without erase or confirm buttons.
  Widget _pad(bool disabled) {
    Widget key(String label) {
      return Padding(
        padding: const EdgeInsets.all(6),
        child: SizedBox(
          width: 82,
          height: 68,
          child: ElevatedButton(
            onPressed: disabled || _busy
                ? null
                : () => _digit(label),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: AppColors.text,
              elevation: 2,
              shadowColor: AppColors.text.withOpacity(0.10),
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 25,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final d in row) key(d),
            ],
          ),

        // Zero centered at the bottom.
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 94),
            key('0'),
            const SizedBox(width: 94),
          ],
        ),
      ],
    );
  }
}
