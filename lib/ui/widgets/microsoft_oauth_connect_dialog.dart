import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_logger.dart';
import '../../core/app_theme.dart';
import '../../inbox/microsoft_oauth_service.dart';

typedef MicrosoftLaunchBrowserFn = Future<bool> Function(Uri uri);

/// Executa o fluxo de conexão Microsoft mais confiável para a plataforma atual.
///
/// Em iOS/iPadOS (especialmente LiveContainer onde custom schemes não são
/// registrados no LaunchServices) e Desktop, exibe o diálogo do **Device Code
/// Flow** com botão de fallback opcional para o redirecionamento direto.
/// Em Web PWA e Android mantém o fluxo PKCE direto de 1 toque.
Future<MicrosoftAuthResult?> connectMicrosoftAccountWithFlow(
  BuildContext context, {
  MicrosoftOAuthService? service,
  String? accountEmailHint,
  bool? forceDeviceCode,
  MicrosoftLaunchBrowserFn? browserLauncher,
}) async {
  final effectiveService = service ?? MicrosoftOAuthService();
  final useDeviceCode =
      forceDeviceCode ??
      MicrosoftOAuthService.prefersDeviceCodeFlowOnCurrentPlatform;

  if (!useDeviceCode) {
    return effectiveService.authenticateUser();
  }

  return showDialog<MicrosoftAuthResult>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => MicrosoftDeviceCodeDialog(
      service: effectiveService,
      accountEmailHint: accountEmailHint,
      browserLauncher: browserLauncher,
    ),
  );
}

/// Diálogo acessível de autenticação Microsoft via Device Code Flow (RFC 8628).
class MicrosoftDeviceCodeDialog extends StatefulWidget {
  final MicrosoftOAuthService service;
  final String? accountEmailHint;
  final MicrosoftLaunchBrowserFn? browserLauncher;
  final Future<void> Function(Duration)? pollWaitOverride;

  const MicrosoftDeviceCodeDialog({
    super.key,
    required this.service,
    this.accountEmailHint,
    this.browserLauncher,
    this.pollWaitOverride,
  });

  @override
  State<MicrosoftDeviceCodeDialog> createState() =>
      _MicrosoftDeviceCodeDialogState();
}

class _MicrosoftDeviceCodeDialogState extends State<MicrosoftDeviceCodeDialog> {
  bool _isLoadingCode = true;
  bool _isFallbackRunning = false;
  bool _cancelled = false;
  bool _copiedFeedback = false;
  String? _errorMessage;
  MicrosoftDeviceCodePrompt? _prompt;
  int _remainingSeconds = 0;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_startDeviceCodeFlow());
  }

  @override
  void dispose() {
    _cancelled = true;
    _countdownTimer?.cancel();
    super.dispose();
  }

  Future<void> _startDeviceCodeFlow() async {
    _countdownTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _isLoadingCode = true;
      _errorMessage = null;
      _copiedFeedback = false;
      _prompt = null;
    });

    try {
      final prompt = await widget.service.requestDeviceCode();
      if (!mounted || _cancelled) return;

      setState(() {
        _isLoadingCode = false;
        _prompt = prompt;
        _remainingSeconds = prompt.expiresInSeconds > 0
            ? prompt.expiresInSeconds
            : 900;
      });

      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _cancelled) return;
        if (_remainingSeconds <= 1) {
          _countdownTimer?.cancel();
          setState(() => _remainingSeconds = 0);
        } else {
          setState(() => _remainingSeconds--);
        }
      });

      final result = await widget.service.pollDeviceCodeAuthentication(
        prompt,
        isCancelled: () => _cancelled || !mounted,
        waitFn: widget.pollWaitOverride,
      );

      _countdownTimer?.cancel();
      if (!mounted || _cancelled) return;

      if (result != null) {
        Navigator.of(context).pop(result);
      }
    } catch (e, st) {
      _countdownTimer?.cancel();
      AppLogger.warning('Falha no fluxo Microsoft Device Code', e, st);
      if (!mounted || _cancelled) return;
      setState(() {
        _isLoadingCode = false;
        _errorMessage = e.toString().replaceFirst(
          RegExp(r'^Exception:\s*'),
          '',
        );
      });
    }
  }

  Future<void> _copyCodeOnly() async {
    final code = _prompt?.userCode;
    if (code == null || code.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    setState(() => _copiedFeedback = true);
  }

  Future<void> _copyAndOpenMicrosoftLogin() async {
    final prompt = _prompt;
    if (prompt == null) return;
    await _copyCodeOnly();

    final uri = prompt.browserLaunchUri;
    try {
      final launched = widget.browserLauncher != null
          ? await widget.browserLauncher!(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Não foi possível abrir o navegador automaticamente. Acesse ${prompt.verificationUri} e informe o código ${prompt.userCode}.',
            ),
            backgroundColor: Colors.amber.shade800,
          ),
        );
      }
    } catch (e, st) {
      AppLogger.warning('Erro ao abrir URL de login Microsoft', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Abra ${prompt.verificationUri} no Safari e digite o código ${prompt.userCode}.',
            ),
            backgroundColor: Colors.amber.shade800,
          ),
        );
      }
    }
  }

  Future<void> _runDirectBrowserFallback() async {
    _cancelled = true;
    _countdownTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _isFallbackRunning = true;
      _errorMessage = null;
    });

    try {
      final result = await widget.service.authenticateUser();
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (e, st) {
      AppLogger.warning('Falha no fallback PKCE direto Microsoft', e, st);
      if (!mounted) return;
      setState(() {
        _isFallbackRunning = false;
        _cancelled = false;
        _errorMessage = e.toString().replaceFirst(
          RegExp(r'^Exception:\s*'),
          '',
        );
      });
    }
  }

  String _formatCountdown(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final prompt = _prompt;
    final emailHint = widget.accountEmailHint?.trim() ?? '';

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.email_outlined, color: Colors.blue.shade700),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Conectar Hotmail / Outlook',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (emailHint.isNotEmpty) ...[
                Text(
                  'Conta: $emailHint',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (_isLoadingCode || _isFallbackRunning)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Column(
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text(
                        _isFallbackRunning
                            ? 'Aguardando autorização no navegador...'
                            : 'Gerando código seguro da Microsoft...',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                )
              else if (_errorMessage != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.red.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark ? Colors.red.shade200 : Colors.red.shade900,
                    ),
                  ),
                )
              else if (prompt != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Código de verificação Microsoft:',
                        style: TextStyle(fontSize: 11.5),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SelectableText(
                          prompt.userCode,
                          key: const Key('txt_ms_device_user_code'),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 3,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextButton.icon(
                        key: const Key('btn_ms_copy_device_code'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: _copyCodeOnly,
                        icon: Icon(
                          _copiedFeedback ? Icons.check : Icons.copy,
                          size: 16,
                        ),
                        label: Text(
                          _copiedFeedback ? 'Código copiado!' : 'Copiar código',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  key: const Key('btn_ms_open_device_login'),
                  onPressed: _copyAndOpenMicrosoftLogin,
                  icon: const Icon(Icons.open_in_browser, size: 18),
                  label: const Text('Copiar Código e Abrir Microsoft'),
                ),
                const SizedBox(height: 10),
                Text(
                  'Cole o código em ${prompt.verificationUri}, faça login e volte ao app.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Aguardando confirmação (${_formatCountdown(_remainingSeconds)})...',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        if (!kIsWeb &&
            defaultTargetPlatform == TargetPlatform.iOS &&
            !_isFallbackRunning)
          TextButton(
            key: const Key('btn_ms_direct_redirect_fallback'),
            onPressed: _runDirectBrowserFallback,
            child: const Text(
              'Login direto (Safari)',
              style: TextStyle(fontSize: 12),
            ),
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_errorMessage != null && !_isLoadingCode && !_isFallbackRunning)
              TextButton(
                key: const Key('btn_ms_retry_device_code'),
                onPressed: _startDeviceCodeFlow,
                child: const Text('Tentar novamente'),
              ),
            TextButton(
              key: const Key('btn_ms_cancel_device_code'),
              onPressed: () {
                _cancelled = true;
                _countdownTimer?.cancel();
                Navigator.of(context).pop(null);
              },
              child: const Text('Cancelar'),
            ),
          ],
        ),
      ],
    );
  }
}
