import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/config/api_config.dart';
import '../../core/security/session_security_manager.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'auth_session_service.dart';

class AuthDialogs {
  static void showLoginModal(
    BuildContext context,
    AuthSessionService authService, {
    bool isRegister = false,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _AuthSheet(
        authService: authService,
        initialIsRegister: isRegister,
      ),
    );
  }

  static void showRegisterModal(
      BuildContext context, AuthSessionService authService) {
    showLoginModal(context, authService, isRegister: true);
  }

  static void showProfileModal(
      BuildContext context, AuthSessionService authService) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ProfileSheet(authService: authService),
    );
  }
}

enum _AuthSheetView {
  signIn,
  register,
  verifyEmail,
  forgotPassword,
  accountConflict,
}

class _AuthSheet extends StatefulWidget {
  final AuthSessionService authService;
  final bool initialIsRegister;

  const _AuthSheet({
    required this.authService,
    this.initialIsRegister = false,
  });

  @override
  State<_AuthSheet> createState() => _AuthSheetState();
}

class _AuthSheetState extends State<_AuthSheet> {
  late _AuthSheetView _view;
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _loading = false;
  bool _hasUnresolvedConflict = false;
  String? _errorMessage;
  String? _infoMessage;

  @override
  void initState() {
    super.initState();
    widget.authService.addListener(_onAuthServiceChanged);
    if (widget.authService.isAwaitingEmailVerification) {
      _view = _AuthSheetView.verifyEmail;
      _emailController.text =
          widget.authService.pendingVerificationEmail ?? '';
    } else {
      _view = widget.initialIsRegister
          ? _AuthSheetView.register
          : _AuthSheetView.signIn;
    }
  }

  void _onAuthServiceChanged() {
    if (mounted && _loading) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.authService.removeListener(_onAuthServiceChanged);
    if (_hasUnresolvedConflict) {
      _hasUnresolvedConflict = false;
      widget.authService.securityManager?.dismissAccountSwitchLock();
      Future<void>.microtask(
        () => widget.authService.cancelPendingVerification(),
      );
    }
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitCredentials() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final name = _nameController.text.trim();
    final isRegister = _view == _AuthSheetView.register;

    if (isRegister && name.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter your full name.';
        _infoMessage = null;
      });
      return;
    }
    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _errorMessage = 'Please enter a valid email address.';
        _infoMessage = null;
      });
      return;
    }
    if (password.length < 6) {
      setState(() {
        _errorMessage = 'Password must be at least 6 characters.';
        _infoMessage = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    final result = isRegister
        ? await widget.authService.registerWithEmailPassword(
            displayName: name,
            email: email,
            password: password,
          )
        : await widget.authService.signInWithEmailPassword(
            email: email,
            password: password,
          );

    if (!mounted) return;
    _handleAuthActionResult(
      result,
      successBanner: isRegister
          ? 'Account verified and connected! Welcome, $name.'
          : 'Signed in as $email',
    );
  }

  Future<void> _checkVerifiedAndSignIn() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    final result = await widget.authService.completeVerifiedEmailSignIn();
    if (!mounted) return;
    _handleAuthActionResult(
      result,
      successBanner: 'Email verified! Signed in successfully.',
    );
  }

  Future<void> _resendVerification() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    final result = await widget.authService.resendVerificationEmail();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (result.status == AuthActionStatus.emailVerificationRequired) {
        _infoMessage = result.message;
      } else {
        _errorMessage = result.message ?? 'Could not resend verification email.';
      }
    });
  }

  Future<void> _submitPasswordReset() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _errorMessage = 'Please enter a valid email address.';
        _infoMessage = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    final result =
        await widget.authService.sendPasswordResetEmail(email: email);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (result.status == AuthActionStatus.passwordResetSent) {
        _infoMessage = result.message;
        _errorMessage = null;
      } else {
        _errorMessage = result.message ?? 'Could not send password reset email.';
      }
    });
  }

  void _handleAuthActionResult(
    AuthActionResult result, {
    required String successBanner,
  }) {
    if (result.status == AuthActionStatus.authenticated) {
      _hasUnresolvedConflict = false;
      setState(() => _loading = false);
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.emerald,
          content: Text(successBanner),
        ),
      );
      return;
    }

    if (result.status == AuthActionStatus.emailVerificationRequired) {
      setState(() {
        _loading = false;
        _view = _AuthSheetView.verifyEmail;
        _infoMessage = result.message;
        _errorMessage = null;
      });
      return;
    }

    if (result.failureReason == AuthFailureReason.accountConflictLocked) {
      setState(() {
        _loading = false;
        _hasUnresolvedConflict = true;
        _view = _AuthSheetView.accountConflict;
        _errorMessage = result.message;
        _infoMessage = null;
      });
      return;
    }

    setState(() {
      _loading = false;
      _errorMessage =
          result.message ?? 'Authentication failed. Please try again.';
      _infoMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_view) {
      _AuthSheetView.register => 'Create UdharBook Account',
      _AuthSheetView.verifyEmail => 'Verify Your Email',
      _AuthSheetView.forgotPassword => 'Reset Password',
      _AuthSheetView.accountConflict => 'Account Data Protected',
      _AuthSheetView.signIn => 'UdharBook Cloud Sign In',
    };

    final subtitle = switch (_view) {
      _AuthSheetView.register => 'Collaborate and sync with your team',
      _AuthSheetView.verifyEmail =>
        'Email verification is required before cloud access',
      _AuthSheetView.forgotPassword =>
        'We will email you a Firebase password reset link',
      _AuthSheetView.accountConflict =>
        'Previous account records are locked on this device',
      _AuthSheetView.signIn => 'Sync ledgers across multi-user workspaces',
    };

    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        left: 20,
        right: 20,
        top: 24,
      ),
      decoration: BoxDecoration(
        color: AppTheme.elevatedSurface.withValues(alpha: 0.96),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: Colors.white12),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.emerald.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      _view == _AuthSheetView.verifyEmail
                          ? Icons.mark_email_read_outlined
                          : _view == _AuthSheetView.forgotPassword
                              ? Icons.lock_reset_rounded
                              : Icons.cloud_sync_rounded,
                      color: AppTheme.softEmerald,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          subtitle,
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              AnimatedStateSwitcher(
                child: KeyedSubtree(
                  key: ValueKey<_AuthSheetView>(_view),
                  child: switch (_view) {
                    _AuthSheetView.verifyEmail => _buildVerifyEmailView(),
                    _AuthSheetView.forgotPassword => _buildForgotPasswordView(),
                    _AuthSheetView.accountConflict => _buildAccountConflictView(),
                    _ => _buildCredentialsView(),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCredentialsView() {
    final isRegister = _view == _AuthSheetView.register;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          decoration: BoxDecoration(
            color: Colors.black26,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white10),
          ),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _loading
                      ? null
                      : () => setState(() {
                            _view = _AuthSheetView.signIn;
                            _errorMessage = null;
                            _infoMessage = null;
                          }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: !isRegister
                          ? AppTheme.emerald.withValues(alpha: 0.35)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'Sign In',
                      style: TextStyle(
                        color: !isRegister
                            ? AppTheme.softEmerald
                            : Colors.white60,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _loading
                      ? null
                      : () => setState(() {
                            _view = _AuthSheetView.register;
                            _errorMessage = null;
                            _infoMessage = null;
                          }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: isRegister
                          ? AppTheme.emerald.withValues(alpha: 0.35)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      'Register',
                      style: TextStyle(
                        color: isRegister
                            ? AppTheme.softEmerald
                            : Colors.white60,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (isRegister) ...[
          TextField(
            controller: _nameController,
            textInputAction: TextInputAction.next,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: 'Full Name',
              hintText: 'Enter your full name',
              hintStyle: const TextStyle(color: Colors.white38),
              labelStyle: const TextStyle(color: Colors.white60),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.05),
              prefixIcon:
                  const Icon(Icons.person_outline, color: Colors.white60),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: Colors.white12),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            labelText: 'Email Address',
            hintText: 'you@example.com',
            hintStyle: const TextStyle(color: Colors.white38),
            labelStyle: const TextStyle(color: Colors.white60),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.05),
            prefixIcon: const Icon(Icons.email_outlined, color: Colors.white60),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Colors.white12),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          obscureText: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            labelText: 'Password',
            hintText: 'Minimum 6 characters',
            hintStyle: const TextStyle(color: Colors.white38),
            labelStyle: const TextStyle(color: Colors.white60),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.05),
            prefixIcon: const Icon(Icons.lock_outline, color: Colors.white60),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Colors.white12),
            ),
          ),
        ),
        if (!isRegister)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _loading
                  ? null
                  : () => setState(() {
                        _view = _AuthSheetView.forgotPassword;
                        _errorMessage = null;
                        _infoMessage = null;
                      }),
              child: const Text(
                'Forgot password?',
                style: TextStyle(color: AppTheme.softEmerald, fontSize: 12),
              ),
            ),
          )
        else
          const SizedBox(height: 12),
        if (_infoMessage != null) ...[
          Text(_infoMessage!,
              style:
                  const TextStyle(color: AppTheme.softEmerald, fontSize: 12)),
          const SizedBox(height: 10),
        ],
        if (_errorMessage != null) ...[
          Text(_errorMessage!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _loading ? null : _submitCredentials,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.emerald,
              foregroundColor: const Color(0xFF06101B),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: _loading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : Text(
                    isRegister
                        ? 'Create Account & Verify Email'
                        : 'Sign In & Connect',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
        ),
        if (!kReleaseMode) ...[
          const SizedBox(height: 18),
          const Text('Quick Dev Login:',
              style: TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 8),
          Row(
            children: [
              _roleChip('Owner', () {
                widget.authService.loginMock(name: 'Owner Ali', role: 'owner');
                Navigator.pop(context);
              }),
              const SizedBox(width: 8),
              _roleChip('Editor', () {
                widget.authService
                    .loginMock(name: 'Editor Sara', role: 'editor');
                Navigator.pop(context);
              }),
              const SizedBox(width: 8),
              _roleChip('Viewer', () {
                widget.authService
                    .loginMock(name: 'Viewer Tariq', role: 'viewer');
                Navigator.pop(context);
              }),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildVerifyEmailView() {
    final targetEmail = widget.authService.pendingVerificationEmail ??
        _emailController.text.trim();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white12),
          ),
          child: Text(
            targetEmail.isNotEmpty
                ? 'Verification required for $targetEmail.\nOpen the verification link sent to your inbox, then tap Continue below.'
                : 'Open the verification link sent to your inbox, then tap Continue below.',
            style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
          ),
        ),
        if (_loading && widget.authService.connectingMessage != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppTheme.softEmerald,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.authService.connectingMessage!,
                  style: const TextStyle(
                    color: AppTheme.softEmerald,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (!kReleaseMode &&
            ApiConfig.isLoopbackUrl(widget.authService.apiBaseUrl)) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
            ),
            child: Text(
              'Dev target: ${ApiConfig.safeTargetLabel(widget.authService.apiBaseUrl)} '
              '(pass --dart-define=API_BASE_URL=https://... for cloud testing)',
              style: const TextStyle(color: Colors.amberAccent, fontSize: 11),
            ),
          ),
        ],
        if (_infoMessage != null) ...[
          const SizedBox(height: 10),
          Text(_infoMessage!,
              style:
                  const TextStyle(color: AppTheme.softEmerald, fontSize: 12)),
        ],
        if (_errorMessage != null) ...[
          const SizedBox(height: 10),
          Text(_errorMessage!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _loading ? null : _checkVerifiedAndSignIn,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.emerald,
              foregroundColor: const Color(0xFF06101B),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: _loading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Text(
                    "I've Verified — Continue",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _loading ? null : _resendVerification,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.softEmerald,
                  side: const BorderSide(color: AppTheme.emerald),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('Resend Email'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextButton(
                onPressed: _loading
                    ? null
                    : () async {
                        await widget.authService.cancelPendingVerification();
                        if (!mounted) return;
                        setState(() {
                          _view = _AuthSheetView.signIn;
                          _errorMessage = null;
                          _infoMessage = null;
                        });
                      },
                child: const Text(
                  'Use Another Account',
                  style: TextStyle(color: Colors.white60),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildForgotPasswordView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            labelText: 'Account Email Address',
            hintText: 'you@example.com',
            hintStyle: const TextStyle(color: Colors.white38),
            labelStyle: const TextStyle(color: Colors.white60),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.05),
            prefixIcon: const Icon(Icons.email_outlined, color: Colors.white60),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Colors.white12),
            ),
          ),
        ),
        if (_loading && widget.authService.connectingMessage != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppTheme.softEmerald,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.authService.connectingMessage!,
                  style: const TextStyle(
                    color: AppTheme.softEmerald,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (!kReleaseMode &&
            ApiConfig.isLoopbackUrl(widget.authService.apiBaseUrl)) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
            ),
            child: Text(
              'Dev target: ${ApiConfig.safeTargetLabel(widget.authService.apiBaseUrl)} '
              '(pass --dart-define=API_BASE_URL=https://... for cloud testing)',
              style: const TextStyle(color: Colors.amberAccent, fontSize: 11),
            ),
          ),
        ],
        if (_infoMessage != null) ...[
          const SizedBox(height: 10),
          Text(_infoMessage!,
              style:
                  const TextStyle(color: AppTheme.softEmerald, fontSize: 12)),
        ],
        if (_errorMessage != null) ...[
          const SizedBox(height: 10),
          Text(_errorMessage!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: _loading ? null : _submitPasswordReset,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.emerald,
              foregroundColor: const Color(0xFF06101B),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: _loading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Text(
                    'Send Password Reset Email',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton(
            onPressed: _loading
                ? null
                : () => setState(() {
                      _view = _AuthSheetView.signIn;
                      _errorMessage = null;
                      _infoMessage = null;
                    }),
            child: const Text('Back to Sign In',
                style: TextStyle(color: Colors.white60)),
          ),
        ),
      ],
    );
  }

  Widget _buildAccountConflictView() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
          ),
          child: Text(
            _errorMessage ??
                'Encrypted financial records on this device belong to a previous account. Switching accounts without clearing them is blocked to protect both accounts.',
            style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton(
            onPressed: _loading
                ? null
                : () async {
                    _hasUnresolvedConflict = false;
                    widget.authService.securityManager?.dismissAccountSwitchLock();
                    await widget.authService.cancelPendingVerification();
                    if (!mounted) return;
                    setState(() {
                      _view = _AuthSheetView.signIn;
                      _errorMessage = null;
                      _infoMessage =
                          'Sign in with the previous account to unlock your data.';
                    });
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.emerald,
              foregroundColor: const Color(0xFF06101B),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: const Text('Return to Sign In (Keep Previous Data)'),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 44,
          child: OutlinedButton(
            onPressed: _loading
                ? null
                : () async {
                    setState(() => _loading = true);
                    try {
                      await widget.authService.securityManager
                          ?.eraseLockedPreviousAccountData();
                      await widget.authService.cancelPendingVerification();
                      _hasUnresolvedConflict = false;
                      if (!mounted) return;
                      setState(() {
                        _loading = false;
                        _view = _AuthSheetView.signIn;
                        _errorMessage = null;
                        _infoMessage =
                            'Previous device data erased cleanly. You can now sign in.';
                      });
                    } catch (e) {
                      if (!mounted) return;
                      setState(() {
                        _loading = false;
                        _errorMessage = 'Failed to erase device data cleanly: $e';
                      });
                    }
                  },
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: Colors.redAccent),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: const Text(
              'Erase Previous Device Data & Switch',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ),
      ],
    );
  }

  Widget _roleChip(String label, VoidCallback onTap) {
    return ActionChip(
      label: Text(label,
          style: const TextStyle(color: Colors.white70, fontSize: 11)),
      backgroundColor: Colors.white.withValues(alpha: 0.08),
      side: const BorderSide(color: Colors.white12),
      onPressed: onTap,
    );
  }
}

class _ProfileSheet extends StatefulWidget {
  final AuthSessionService authService;

  const _ProfileSheet({required this.authService});

  @override
  State<_ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends State<_ProfileSheet> {
  bool _signingOut = false;

  Future<void> _signOut(LogoutMode mode) async {
    setState(() => _signingOut = true);
    try {
      await widget.authService.logout(mode: mode);
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _signingOut = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text('Sign out failed: $e'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.authService.currentUser;

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppTheme.elevatedSurface.withValues(alpha: 0.96),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 32,
            backgroundColor: AppTheme.emerald,
            child: Text(
              (user?.displayName.isNotEmpty == true)
                  ? user!.displayName[0].toUpperCase()
                  : 'U',
              style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.white),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            user?.displayName ?? 'Guest User',
            style: const TextStyle(
                color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
          ),
          Text(
            (user != null && user.email.isNotEmpty)
                ? user.email
                : 'Not connected to cloud',
            style: const TextStyle(color: Colors.white54, fontSize: 13),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Active Role:',
                    style: TextStyle(color: Colors.white70)),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.emerald.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    user?.workspaces.values.firstOrNull?.toUpperCase() ??
                        'LOCAL ONLY',
                    style: const TextStyle(
                        color: AppTheme.softEmerald,
                        fontWeight: FontWeight.bold,
                        fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: OutlinedButton.icon(
              onPressed: _signingOut
                  ? null
                  : () => _signOut(LogoutMode.keepLocalData),
              icon: _signingOut
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white70),
                    )
                  : const Icon(Icons.logout_rounded, color: Colors.white70),
              label: Text(
                _signingOut ? 'Signing Out...' : 'Sign Out (Keep Encrypted Data)',
                style: const TextStyle(color: Colors.white),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.white24),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: OutlinedButton.icon(
              onPressed: _signingOut
                  ? null
                  : () => _signOut(LogoutMode.clearLocalData),
              icon: const Icon(Icons.delete_forever_outlined,
                  color: Colors.redAccent),
              label: const Text(
                'Sign Out & Erase Device Data',
                style: TextStyle(color: Colors.redAccent),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.redAccent),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
