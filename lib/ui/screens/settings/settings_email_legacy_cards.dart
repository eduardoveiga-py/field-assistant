part of '../settings_screen.dart';

extension _SettingsEmailLegacyCards on _SettingsScreenState {
  Future<void> _persistEmailAccountConfig({
    required AppDatabase db,
    required String email,
    required String pass,
    required String imapHost,
    required int imapPort,
    required String smtpHost,
    required int smtpPort,
    required String smtpSecurity,
  }) async {
    final now = Value(DateTime.now());
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_imap_email',
            value: email,
            updatedAt: now,
          ),
        );
    await const FlutterSecureStorage().write(
      key: 'jw_imap_password',
      value: pass,
    );
    await (db.delete(
      db.appKvStore,
    )..where((t) => t.key.equals('jw_imap_password'))).go();
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_imap_host',
            value: imapHost,
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_imap_port',
            value: imapPort.toString(),
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_smtp_host',
            value: smtpHost,
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_smtp_port',
            value: smtpPort.toString(),
            updatedAt: now,
          ),
        );
    await db
        .into(db.appKvStore)
        .insertOnConflictUpdate(
          AppKvStoreCompanion.insert(
            key: 'jw_smtp_security',
            value: smtpSecurity,
            updatedAt: now,
          ),
        );
    final acc = EmailAccount(
      id: EmailAccountsManager.legacyImapAccountId,
      name: 'JWPUB / IMAP Principal',
      email: email,
      providerType: email.toLowerCase().contains('jwpub')
          ? EmailProviderType.jwpub
          : EmailProviderType.custom,
      incomingHost: imapHost,
      incomingPort: imapPort,
      incomingProtocol: 'imap',
      outgoingHost: smtpHost,
      outgoingPort: smtpPort,
      outgoingSecurity: smtpSecurity,
      outgoingProtocol: 'smtp',
      username: email,
      createdAt: DateTime.now(),
    );
    await EmailAccountsManager.saveAccount(db, acc, password: pass);
  }

  Future<void> _testAndSaveJwEmail({bool includeImap = true}) async {
    final email = _jwEmailCtrl.text.trim();
    final pass = _jwPasswordCtrl.text;
    final imapHost = _jwHostCtrl.text.trim().isNotEmpty
        ? _jwHostCtrl.text.trim()
        : 'mail.jw.org';
    final imapPort = int.tryParse(_jwPortCtrl.text.trim()) ?? 993;
    final smtpHost = _jwSmtpHostCtrl.text.trim().isNotEmpty
        ? _jwSmtpHostCtrl.text.trim()
        : imapHost;
    final defaultSmtpPort = _jwSmtpSecurity == 'ssl' ? 465 : 587;
    final smtpPort =
        int.tryParse(_jwSmtpPortCtrl.text.trim()) ?? defaultSmtpPort;

    if (email.isEmpty || pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Preencha o e-mail e a senha antes de testar a conexão.',
          ),
        ),
      );
      return;
    }

    _updateState(() => _isTestingJwEmail = true);
    try {
      if (includeImap) {
        const imapClient = JwImapClient();
        await imapClient.verifyConnection(
          host: imapHost,
          port: imapPort,
          username: email,
          password: pass,
        );
      }

      const smtpClient = JwSmtpClient();
      await smtpClient.verifyConnection(
        host: smtpHost,
        port: smtpPort,
        username: email,
        password: pass,
        securityMode: _jwSmtpSecurity,
      );

      final db = ref.read(repositoryProvider).db;
      await _persistEmailAccountConfig(
        db: db,
        email: email,
        pass: pass,
        imapHost: imapHost,
        imapPort: imapPort,
        smtpHost: smtpHost,
        smtpPort: smtpPort,
        smtpSecurity: _jwSmtpSecurity,
      );

      await db
          .into(db.appKvStore)
          .insertOnConflictUpdate(
            AppKvStoreCompanion.insert(
              key: 'jw_mail_protocol',
              value: 'imap',
              updatedAt: Value(DateTime.now()),
            ),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              includeImap
                  ? 'Conexões IMAP e SMTP verificadas com sucesso! Configurações salvas com segurança.'
                  : 'Conexão SMTP ($smtpHost:$smtpPort) verificada com sucesso! Configurações salvas.',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Falha na verificação de e-mail: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    } finally {
      if (mounted) _updateState(() => _isTestingJwEmail = false);
    }
  }

  Future<void> _testExchange() async {
    final host = _exchangeHostCtrl.text.trim();
    final email = _exchangeEmailCtrl.text.trim();
    final password = _exchangePasswordCtrl.text;
    if (host.isEmpty || email.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Informe servidor, usuário e senha Exchange.'),
        ),
      );
      return;
    }
    _updateState(() => _isTestingExchange = true);
    try {
      const storage = FlutterSecureStorage();
      var deviceId = await storage.read(key: 'jw_eas_device_id');
      if (deviceId == null || deviceId.isEmpty) {
        deviceId = const Uuid().v4().replaceAll('-', '');
        await storage.write(key: 'jw_eas_device_id', value: deviceId);
      }
      final session = ExchangeProtocolSession(
        host: host,
        username: email,
        password: password,
        deviceId: deviceId,
      );
      try {
        await session.inboxId();
      } finally {
        session.close();
      }
      await storage.write(key: 'jw_eas_password', value: password);
      final db = ref.read(repositoryProvider).db;
      await db.transaction(() async {
        final now = Value(DateTime.now());
        for (final entry in {
          'jw_eas_host': host.toLowerCase(),
          'jw_eas_email': email,
          'jw_mail_protocol': 'exchange',
        }.entries) {
          await db
              .into(db.appKvStore)
              .insertOnConflictUpdate(
                AppKvStoreCompanion.insert(
                  key: entry.key,
                  value: entry.value,
                  updatedAt: now,
                ),
              );
        }
      });
      final easAcc = EmailAccount.createPreset(
        id: EmailAccountsManager.legacyEasAccountId,
        providerType: EmailProviderType.exchange,
        name: 'Exchange Principal',
        email: email,
        username: email,
        customHost: host.toLowerCase(),
      );
      await EmailAccountsManager.saveAccount(db, easAcc, password: password);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Conexão Exchange verificada e salva. As mensagens ainda não foram baixadas: abra Inbox & JW Mail e toque em Sincronizar.',
            ),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 10),
          ),
        );
      }
    } catch (e) {
      String message =
          'Não foi possível verificar o Exchange. Confira servidor, autenticação e rede.';
      if (e is ExchangeException) message = e.message;
      if (e is eas.EasAuthException) message = 'Autenticação Exchange recusada. O provedor pode exigir OAuth ou outro método.';
      if (e is eas.EasForbiddenException) {
        message = 'O servidor negou acesso para este dispositivo ou conta.';
      }
      if (e is eas.EasCommandException && e.requiresProvisioning) message = 'O servidor exige políticas de segurança que o app ainda não aplica.';
      if (e is eas.EasRemoteWipeException) message = 'O servidor solicita ação de segurança; nada foi apagado ou confirmado pelo aplicativo.';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } finally {
      if (mounted) _updateState(() => _isTestingExchange = false);
    }
  }

  Widget _buildExchangeConfigCard() => Card(
    child: ExpansionTile(
      title: const Text(
        'Exchange ActiveSync',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Conexão com servidor Exchange corporativo/teocrático para sincronização de pastas de e-mail e envio direto via protocolo ActiveSync.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _exchangeEmailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Usuário Exchange',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _exchangePasswordCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Senha Exchange',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _exchangeHostCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Servidor Exchange (somente nome)',
                  hintText: 'eas.exemplo.org',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Use somente o servidor oficial autorizado pelo provedor; sua senha será enviada a esse servidor via HTTPS.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _isTestingExchange ? null : _testExchange,
                child: Text(
                  _isTestingExchange
                      ? 'Testando Exchange...'
                      : 'Testar Exchange e salvar',
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildJwEmailConfigCard(bool isDark) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.mark_email_unread_outlined,
                  color: AppTheme.primaryBlue,
                  size: 22,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Sincronização e Envio de E-mail (IMAP / SMTP)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Use os servidores e portas IMAP e SMTP fornecidos pelo seu provedor. Exchange ActiveSync não é IMAP/SMTP; o teste não valida esse protocolo. O teste IMAP verifica acesso à INBOX sem baixar mensagens.',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? const Color(0xFFCBD5E1) : AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _jwEmailCtrl,
              decoration: const InputDecoration(
                labelText: 'E-mail Teocrático *',
                hintText: 'ex: usuario@jw.org ou usuario@jwpub.org',
                prefixIcon: Icon(Icons.email_outlined, size: 18),
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _jwPasswordCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Senha ou Senha de Aplicativo *',
                prefixIcon: Icon(Icons.lock_outline, size: 18),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _jwHostCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Servidor IMAP (Entrada)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 1,
                  child: TextField(
                    controller: _jwPortCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Porta',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _jwSmtpHostCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Servidor SMTP (Saída)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 1,
                  child: TextField(
                    controller: _jwSmtpPortCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Porta',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Text(
                  'Segurança SMTP:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 10),
                ChoiceChip(
                  label: const Text('STARTTLS (587)'),
                  selected: _jwSmtpSecurity == 'starttls',
                  onSelected: (_) {
                    _updateState(() {
                      _jwSmtpSecurity = 'starttls';
                      if (_jwSmtpPortCtrl.text.trim() == '465' ||
                          _jwSmtpPortCtrl.text.trim().isEmpty) {
                        _jwSmtpPortCtrl.text = '587';
                      }
                    });
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('SSL/TLS (465)'),
                  selected: _jwSmtpSecurity == 'ssl',
                  onSelected: (_) {
                    _updateState(() {
                      _jwSmtpSecurity = 'ssl';
                      if (_jwSmtpPortCtrl.text.trim() == '587' ||
                          _jwSmtpPortCtrl.text.trim().isEmpty) {
                        _jwSmtpPortCtrl.text = '465';
                      }
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                  icon: _isTestingJwEmail
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.save_outlined, size: 18),
                  label: Text(
                    _isTestingJwEmail
                        ? 'Testando Conexão...'
                        : 'Testar IMAP/SMTP e Salvar',
                  ),
                  onPressed: _isTestingJwEmail
                      ? null
                      : () => _testAndSaveJwEmail(includeImap: true),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text('Testar Só SMTP'),
                  onPressed: _isTestingJwEmail
                      ? null
                      : () => _testAndSaveJwEmail(includeImap: false),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.clear, size: 16),
                  label: const Text('Limpar'),
                  onPressed: () async {
                    final db = ref.read(repositoryProvider).db;
                    await const FlutterSecureStorage().delete(
                      key: 'jw_imap_password',
                    );
                    for (final k in const [
                      'jw_imap_email',
                      'jw_imap_password',
                      'jw_imap_host',
                      'jw_imap_port',
                      'jw_smtp_host',
                      'jw_smtp_port',
                      'jw_smtp_security',
                    ]) {
                      await (db.delete(
                        db.appKvStore,
                      )..where((t) => t.key.equals(k))).go();
                    }
                    _updateState(() {
                      _jwEmailCtrl.clear();
                      _jwPasswordCtrl.clear();
                      _jwHostCtrl.text = 'mail.jw.org';
                      _jwPortCtrl.text = '993';
                      _jwSmtpHostCtrl.text = 'mail.jw.org';
                      _jwSmtpPortCtrl.text = '587';
                      _jwSmtpSecurity = 'starttls';
                    });
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Configurações removidas.'),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
