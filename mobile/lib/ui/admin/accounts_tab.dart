import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api/api_client.dart';
import '../common.dart';

/// Roles de las cuentas que crea administración: los participantes se registran solos en la app.
const staffRoles = ['trainer', 'nutritionist', 'admin'];
const accountStatusLabels = {'active': 'Activa', 'blocked': 'Bloqueada', 'deleted': 'Eliminada'};

/// Cuentas y roles (CU-26): lista, creación de cuentas del equipo, cambio de rol y bloqueo. Las validaciones son las de la API.
class AccountsTab extends StatefulWidget {
  const AccountsTab({super.key, required this.api, required this.onShowAudit});
  final ApiClient api;
  /// Abre la auditoría con los eventos de una cuenta.
  final void Function(Map<String, dynamic> user) onShowAudit;

  @override
  State<AccountsTab> createState() => _AccountsTabState();
}

class _AccountsTabState extends State<AccountsTab> {
  String? _role;

  Future<List<Map<String, dynamic>>> _load() async =>
      ((await widget.api.get('/api/admin/users${_role == null ? '' : '?role=$_role'}') as Map)['users'] as List).cast<Map<String, dynamic>>();

  String _name(Map<String, dynamic> user) => user['email'] as String? ?? 'Cuenta eliminada';

  Future<void> _update(Map<String, dynamic> user, Map<String, dynamic> change, String done, Future<void> Function() reload) async {
    try {
      await widget.api.patch('/api/admin/users/${user['id']}', change);
      await reload();
      if (mounted) showMessage(context, done);
    } on ApiException catch (error) {
      if (mounted) showMessage(context, error.message);
    }
  }

  Future<void> _changeRole(Map<String, dynamic> user, Future<void> Function() reload) async {
    final role = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('Cambiar el rol de ${_name(user)}'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Callout(child: Text('Al cambiar el rol se cierran sus sesiones abiertas: tendrá que iniciar sesión de nuevo.')),
          ),
          for (final MapEntry(key: role, value: label) in roleLabels.entries)
            SimpleDialogOption(
              key: Key('role-option-$role'),
              onPressed: () => Navigator.pop(dialogContext, role),
              child: Row(children: [
                Expanded(child: Text(label)),
                if (user['role'] == role) Icon(Icons.check, size: 18, color: Theme.of(dialogContext).colorScheme.primary),
              ]),
            ),
        ],
      ),
    );
    if (role == null || role == user['role'] || !mounted) return;
    await _update(user, {'role': role}, 'Rol cambiado a ${roleLabels[role]}. Sus sesiones abiertas se cerraron.', reload);
  }

  Future<void> _block(Map<String, dynamic> user, Future<void> Function() reload) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Bloquear la cuenta'),
        content: Text('${_name(user)} no podrá iniciar sesión y se cierran sus sesiones abiertas. Puedes desbloquearla después.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
          FilledButton(key: const Key('confirm-block'), onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Bloquear')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _update(user, {'status': 'blocked'}, 'Cuenta bloqueada. Sus sesiones abiertas se cerraron.', reload);
  }

  Future<void> _create(Future<void> Function() reload) async {
    final created = await showDialog<({Map<String, dynamic> user, String password})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _NewAccountDialog(api: widget.api),
    );
    if (created == null || !mounted) return;
    await reload();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('account-created'),
        title: const Text('Cuenta creada'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${created.user['email']} · ${roleLabels[created.user['role']]}'),
          const SizedBox(height: 12),
          const Text('Entrégale la contraseña temporal por un canal seguro. La cambia en el menú de su cuenta al entrar.'),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: SelectableText(created.password, key: const Key('created-password'), style: const TextStyle(fontFeatures: tabularFigures, fontWeight: FontWeight.w700))),
            IconButton(
              key: const Key('copy-password'),
              tooltip: 'Copiar contraseña',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: created.password));
                if (dialogContext.mounted) showMessage(dialogContext, 'Contraseña copiada.');
              },
            ),
          ]),
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Listo'))],
      ),
    );
  }

  Widget _filters(Future<void> Function() reload) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final role in [null, ...staffRoles, 'user'])
          ChoiceChip(
            key: Key('accounts-role-${role ?? 'all'}'),
            label: Text(switch (role) { null => 'Todas', 'user' => 'Participantes', _ => roleLabels[role]! }),
            selected: _role == role,
            onSelected: (_) {
              setState(() => _role = role);
              reload();
            },
          ),
      ]);

  Widget _account(Map<String, dynamic> user, Future<void> Function() reload) {
    final tokens = FitTokens.of(context);
    final status = user['status'] as String;
    final own = user['id'] == widget.api.user?.id;
    return Card(
      child: ListTile(
        key: Key('account-${user['id']}'),
        title: Text(_name(user), overflow: TextOverflow.ellipsis),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Pill(roleLabels[user['role']] ?? user['role'] as String, icon: user['role'] == 'user' ? Icons.person_outline : Icons.badge_outlined),
            if (status != 'active') Pill(accountStatusLabels[status] ?? status, icon: Icons.block, color: tokens.danger, textKey: Key('account-status-${user['id']}')),
            if (user['isFictitious'] == true) const Pill('Ficticia'),
            if (own) Pill('Tu cuenta', color: tokens.accent),
            Text('Creada el ${formatDate(user['createdAt'] as String)}', style: TextStyle(fontSize: 12, color: tokens.muted)),
          ]),
        ),
        trailing: PopupMenuButton<String>(
          key: Key('account-actions-${user['id']}'),
          tooltip: 'Acciones de la cuenta',
          onSelected: (action) => switch (action) {
            'role' => _changeRole(user, reload),
            'block' => _block(user, reload),
            'unblock' => _update(user, {'status': 'active'}, 'Cuenta desbloqueada: ya puede iniciar sesión.', reload),
            _ => widget.onShowAudit(user),
          },
          itemBuilder: (context) => [
            if (status != 'deleted') ...[
              const PopupMenuItem(value: 'role', child: Text('Cambiar rol')),
              if (status == 'blocked') const PopupMenuItem(value: 'unblock', child: Text('Desbloquear')) else const PopupMenuItem(value: 'block', child: Text('Bloquear')),
            ],
            const PopupMenuItem(value: 'audit', child: Text('Ver en la auditoría')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Loader<List<Map<String, dynamic>>>(
      keepPrevious: true,
      load: _load,
      builder: (context, users, reload) => Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(key: const Key('new-account'), onPressed: () => _create(reload), icon: const Icon(Icons.person_add_alt), label: const Text('Nueva cuenta')),
        body: PageList(
          maxWidth: 760,
          children: [
            const SizedBox(height: 12),
            _filters(reload),
            const SizedBox(height: 8),
            Text(
              'Las cuentas del equipo se crean aquí; los participantes se registran solos. Se muestran las 200 más recientes.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (users.isEmpty)
              const EmptyState(key: Key('accounts-empty'), icon: Icons.group_outlined, title: 'No hay cuentas con este rol', message: Text('Elige otro filtro o crea una cuenta nueva.')),
            for (final user in users) _account(user, reload),
            const SizedBox(height: 64),
          ],
        ),
      ),
    );
  }
}

/// Formulario de una cuenta nueva del equipo: correo, rol y contraseña temporal (escrita o generada).
class _NewAccountDialog extends StatefulWidget {
  const _NewAccountDialog({required this.api});
  final ApiClient api;

  @override
  State<_NewAccountDialog> createState() => _NewAccountDialogState();
}

class _NewAccountDialogState extends State<_NewAccountDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String _role = 'trainer';
  bool _visible = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Contraseña temporal al azar, sin caracteres que se confunden al dictarla (0 y O, 1, l e I).
  void _generate() {
    const alphabet = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    setState(() {
      _password.text = List.generate(14, (_) => alphabet[random.nextInt(alphabet.length)]).join();
      _visible = true;
      _error = null;
    });
  }

  Future<void> _save() async {
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.post('/api/admin/users', {'email': _email.text.trim(), 'role': _role, 'password': _password.text}) as Map<String, dynamic>;
      if (mounted) Navigator.pop(context, (user: response['user'] as Map<String, dynamic>, password: _password.text));
    } on ApiException catch (error) {
      if (mounted) setState(() { _busy = false; _error = error.message; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nueva cuenta del equipo'),
      content: SingleChildScrollView(
        // Ancho suficiente para que la etiqueta de la contraseña no se corte junto a sus dos botones.
        child: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const Key('account-email'), controller: _email, keyboardType: TextInputType.emailAddress, autofillHints: const [AutofillHints.email], decoration: const InputDecoration(labelText: 'Correo')),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: const Key('account-role'),
            isExpanded: true,
            initialValue: _role,
            decoration: const InputDecoration(labelText: 'Rol'),
            items: [for (final role in staffRoles) DropdownMenuItem(value: role, child: Text(roleLabels[role]!))],
            onChanged: (value) => setState(() => _role = value!),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('account-password'),
            controller: _password,
            obscureText: !_visible,
            autofillHints: const [AutofillHints.newPassword],
            decoration: InputDecoration(
              labelText: 'Contraseña temporal',
              helperText: 'Mínimo 10 caracteres. La persona la cambia en el menú de su cuenta al entrar.',
              helperMaxLines: 3,
              suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  key: const Key('account-password-visibility'),
                  tooltip: _visible ? 'Ocultar' : 'Mostrar',
                  icon: Icon(_visible ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                  onPressed: () => setState(() => _visible = !_visible),
                ),
                IconButton(key: const Key('generate-password'), tooltip: 'Generar una al azar', icon: const Icon(Icons.casino_outlined), onPressed: _generate),
              ]),
            ),
          ),
          if (_error != null)
            Callout(
              key: const Key('account-error'),
              icon: Icons.error_outline,
              color: Theme.of(context).colorScheme.error,
              margin: const EdgeInsets.only(top: 12),
              child: Text(_error!),
            ),
        ])),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(key: const Key('save-account'), onPressed: _busy ? null : _save, child: Text(_busy ? 'Creando…' : 'Crear cuenta')),
      ],
    );
  }
}
