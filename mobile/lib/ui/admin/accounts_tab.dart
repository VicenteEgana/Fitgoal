import 'dart:math';

import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../common.dart';

const roleLabels = {'user': 'Participante', 'trainer': 'Preparador físico', 'nutritionist': 'Nutricionista', 'admin': 'Administración'};
const roleIcons = {
  'user': Icons.person_outline,
  'trainer': Icons.fitness_center,
  'nutritionist': Icons.restaurant_menu,
  'admin': Icons.admin_panel_settings_outlined,
};

/// Roles que administración puede crear: los participantes se registran solos.
const staffRoles = ['trainer', 'nutritionist', 'admin'];

/// Contraseña inicial al azar, sin caracteres que se confunden (0/O, 1/l/I), para entregarla por un canal seguro.
String generatePassword([Random? random]) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789-';
  final source = random ?? Random.secure();
  return List.generate(16, (_) => alphabet[source.nextInt(alphabet.length)]).join();
}

/// Cuentas y roles (CU-26): crea cuentas del equipo, cambia roles y bloquea o desbloquea cuentas. La API invalida las sesiones
/// de la cuenta al cambiar su rol o bloquearla, impide modificar la propia y no cambia el rol de quien ya aprobó contenido.
class AccountsTab extends StatefulWidget {
  const AccountsTab({super.key, required this.api});
  final ApiClient api;

  @override
  State<AccountsTab> createState() => _AccountsTabState();
}

class _AccountsTabState extends State<AccountsTab> {
  String? _role;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final role = _role;
    final data = await widget.api.get('/api/admin/users${role == null ? '' : '?role=$role'}') as Map;
    return (data['users'] as List).cast<Map<String, dynamic>>();
  }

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
    var role = user['role'] as String;
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Cambiar rol'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(user['email'] as String),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const Key('role-choice'),
              isExpanded: true,
              initialValue: role,
              decoration: const InputDecoration(labelText: 'Rol'),
              items: [for (final entry in roleLabels.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value))],
              onChanged: (value) => setDialog(() => role = value!),
            ),
            const SizedBox(height: 12),
            Text(
              'Al cambiar el rol se cierran todas las sesiones de esta cuenta. Si ya aprobó contenido del catálogo, su rol no se cambia: '
              'crea una cuenta nueva para conservar la evidencia de quién aprobó.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
            FilledButton(key: const Key('confirm-role'), onPressed: role == user['role'] ? null : () => Navigator.pop(dialogContext, role), child: const Text('Cambiar rol')),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await _update(user, {'role': chosen}, 'Rol cambiado a ${roleLabels[chosen]}. Sus sesiones abiertas se cerraron.', reload);
  }

  Future<void> _block(Map<String, dynamic> user, Future<void> Function() reload) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Bloquear la cuenta?'),
        content: Text('${user['email']} no podrá iniciar sesión y se cerrarán sus sesiones abiertas. Puedes desbloquearla después.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
          FilledButton(key: const Key('confirm-block'), onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Bloquear')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _update(user, {'status': 'blocked'}, 'Cuenta bloqueada.', reload);
  }

  Future<void> _create(Future<void> Function() reload) async {
    final email = TextEditingController();
    final password = TextEditingController();
    var role = 'trainer';
    var visible = false;
    String? error;
    var saving = false;
    final created = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) {
          Future<void> save() async {
            setDialog(() {
              saving = true;
              error = null;
            });
            try {
              final result = await widget.api.post('/api/admin/users', {'email': email.text.trim(), 'password': password.text, 'role': role}) as Map<String, dynamic>;
              if (dialogContext.mounted) Navigator.pop(dialogContext, result['user'] as Map<String, dynamic>);
            } on ApiException catch (failure) {
              if (dialogContext.mounted) {
                setDialog(() {
                  saving = false;
                  error = failure.message;
                });
              }
            }
          }

          return AlertDialog(
            title: const Text('Nueva cuenta del equipo'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                TextField(key: const Key('new-account-email'), controller: email, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: const InputDecoration(labelText: 'Correo')),
                DropdownButtonFormField<String>(
                  key: const Key('new-account-role'),
                  isExpanded: true,
                  initialValue: role,
                  decoration: const InputDecoration(labelText: 'Rol'),
                  items: [for (final key in staffRoles) DropdownMenuItem(value: key, child: Text(roleLabels[key]!))],
                  onChanged: (value) => setDialog(() => role = value!),
                ),
                TextField(
                  key: const Key('new-account-password'),
                  controller: password,
                  obscureText: !visible,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Contraseña inicial (mínimo 10 caracteres)',
                    suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: visible ? 'Ocultar' : 'Mostrar',
                        icon: Icon(visible ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                        onPressed: () => setDialog(() => visible = !visible),
                      ),
                      IconButton(
                        key: const Key('generate-password'),
                        tooltip: 'Generar una al azar',
                        icon: const Icon(Icons.casino_outlined),
                        onPressed: () => setDialog(() {
                          password.text = generatePassword();
                          visible = true;
                        }),
                      ),
                    ]),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Entrega la contraseña por un canal seguro y pide a la persona que la cambie al entrar (menú de la cuenta → Cambiar contraseña). '
                  'Los participantes no se crean aquí: se registran solos y aceptan sus consentimientos.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!, key: const Key('new-account-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
              ]),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
              FilledButton(key: const Key('save-account'), onPressed: saving ? null : save, child: const Text('Crear cuenta')),
            ],
          );
        },
      ),
    );
    if (created == null || !mounted) return;
    await reload();
    if (mounted) showMessage(context, 'Cuenta creada: ${created['email']} (${roleLabels[created['role']]}).');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = FitTokens.of(context);
    return Loader<List<Map<String, dynamic>>>(
      load: _load,
      keepPrevious: true,
      builder: (context, users, reload) {
        final query = _search.text.trim().toLowerCase();
        final shown = query.isEmpty ? users : users.where((user) => ((user['email'] as String?) ?? '').toLowerCase().contains(query)).toList();
        return Scaffold(
          backgroundColor: Colors.transparent,
          floatingActionButton: FloatingActionButton.extended(key: const Key('new-account'), onPressed: () => _create(reload), icon: const Icon(Icons.person_add_alt_1_outlined), label: const Text('Nueva cuenta')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
            children: [
              TextField(
                key: const Key('account-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar por correo', isDense: true),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final entry in {null: 'Todas', ...roleLabels}.entries)
                  ChoiceChip(
                    key: Key('role-filter-${entry.key ?? 'all'}'),
                    label: Text(entry.value),
                    selected: _role == entry.key,
                    onSelected: (_) {
                      setState(() => _role = entry.key);
                      reload();
                    },
                  ),
              ]),
              const SizedBox(height: 8),
              Text(
                'Cambiar el rol o bloquear una cuenta cierra todas sus sesiones. No puedes modificar tu propia cuenta.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              if (shown.isEmpty)
                const EmptyState(key: Key('accounts-empty'), icon: Icons.person_search_outlined, title: 'No hay cuentas para este filtro', message: Text('Prueba con otro rol o borra la búsqueda.')),
              for (final user in shown) _AccountCard(
                user: user,
                isSelf: user['id'] == widget.api.user?.id,
                tokens: tokens,
                onAction: (action) => switch (action) {
                  'role' => _changeRole(user, reload),
                  'block' => _block(user, reload),
                  _ => _update(user, {'status': 'active'}, 'Cuenta desbloqueada: ya puede iniciar sesión.', reload),
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.user, required this.isSelf, required this.tokens, required this.onAction});
  final Map<String, dynamic> user;
  final bool isSelf;
  final FitTokens tokens;
  final void Function(String action) onAction;

  @override
  Widget build(BuildContext context) {
    final status = user['status'] as String;
    final deleted = status == 'deleted' || user['email'] == null;
    final role = user['role'] as String;
    final details = [
      roleLabels[role] ?? role,
      'creada el ${formatDateTime(user['createdAt'] as String)}',
      if (user['isFictitious'] == true) 'ficticia',
      if (user['enrolledAt'] != null) 'inscrita en el piloto',
    ];
    return Card(
      child: ListTile(
        key: Key('account-${user['id']}'),
        leading: Icon(roleIcons[role] ?? Icons.person_outline),
        title: Text(deleted ? 'Cuenta eliminada' : '${user['email']}${isSelf ? ' (tú)' : ''}'),
        // El estado va bajo los datos y no a la derecha: en un teléfono el correo conserva todo el ancho.
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(details.join(' · ')),
          if (status == 'blocked' || deleted)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: deleted
                  ? StatusChip('Eliminada', color: Theme.of(context).disabledColor)
                  : StatusChip('Bloqueada', key: Key('blocked-${user['id']}'), color: tokens.danger),
            ),
        ]),
        trailing: deleted || isSelf
            ? null
            : PopupMenuButton<String>(
                key: Key('account-actions-${user['id']}'),
                tooltip: 'Acciones',
                onSelected: onAction,
                itemBuilder: (context) => [
                  const PopupMenuItem(value: 'role', child: Text('Cambiar rol')),
                  if (status == 'blocked')
                    const PopupMenuItem(value: 'unblock', child: Text('Desbloquear'))
                  else
                    const PopupMenuItem(value: 'block', child: Text('Bloquear')),
                ],
              ),
      ),
    );
  }
}
