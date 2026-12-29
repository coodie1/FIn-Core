import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../core/workspaces/active_workspace_controller.dart';
import '../../domain/repositories/repositories.dart';

/// Cloud-direct repository implementation that communicates with the UdharBook Cloud API.
/// Used for direct queries or online operations when authoritative server access is needed.
class CloudTransactionRepository implements ITransactionRepository {
  final String baseUrl;
  final String Function() getAuthToken;
  final http.Client _client;

  CloudTransactionRepository({
    required this.baseUrl,
    required this.getAuthToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        'authorization': 'Bearer ${getAuthToken()}',
      };

  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async {
    final wsId = workspaceId?.trim();
    if (wsId == null || WorkspaceIdValidator.isPlaceholder(wsId)) {
      throw ArgumentError.value(
        workspaceId,
        'workspaceId',
        'A valid server workspace ID is required to fetch cloud transactions.',
      );
    }
    final uri = Uri.parse('$baseUrl/api/v1/workspaces/$wsId/transactions');
    final res = await _client.get(uri, headers: _headers);
    if (res.statusCode != 200) return [];

    final list = jsonDecode(res.body) as List<dynamic>? ?? [];
    return list.map((json) {
      final map = json as Map<String, dynamic>;
      // Map server schema to LedgerTransaction
      return LedgerTransaction(
        id: map['id'] as String,
        workspaceId: map['workspace_id'] as String?,
        type: TransactionType.values.byName(map['type'] as String),
        description: map['description'] as String,
        amount: Money.fromPaisa(map['amount_paisa'] as int),
        date: DateTime.parse(map['date'] as String),
        category: map['category'] as String?,
        notes: map['notes'] as String?,
      );
    }).toList();
  }

  @override
  Future<LedgerTransaction?> getById(String id) async {
    final uri = Uri.parse('$baseUrl/api/v1/transactions/$id');
    final res = await _client.get(uri, headers: _headers);
    if (res.statusCode != 200) return null;
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return LedgerTransaction(
      id: map['id'] as String,
      workspaceId: map['workspace_id'] as String?,
      type: TransactionType.values.byName(map['type'] as String),
      description: map['description'] as String,
      amount: Money.fromPaisa(map['amount_paisa'] as int),
      date: DateTime.parse(map['date'] as String),
      category: map['category'] as String?,
      notes: map['notes'] as String?,
    );
  }

  @override
  Future<void> save(LedgerTransaction transaction) async {
    final wsId = transaction.workspaceId?.trim();
    if (wsId == null || WorkspaceIdValidator.isPlaceholder(wsId)) {
      throw ArgumentError.value(
        transaction.workspaceId,
        'transaction.workspaceId',
        'A valid server workspace ID is required to save a cloud transaction.',
      );
    }
    final uri = Uri.parse('$baseUrl/api/v1/transactions');
    await _client.post(
      uri,
      headers: _headers,
      body: jsonEncode({
        'id': transaction.id,
        'workspace_id': wsId,
        'type': transaction.type.name,
        'description': transaction.description,
        'amount_paisa': transaction.amount.paisa,
        'date': transaction.date.toIso8601String(),
        'category': transaction.category,
        'notes': transaction.notes,
      }),
    );
  }

  @override
  Future<void> delete(String id) async {
    final uri = Uri.parse('$baseUrl/api/v1/transactions/$id');
    await _client.delete(uri, headers: _headers);
  }
}

class CloudPersonRepository implements IPersonRepository {
  final String baseUrl;
  final String Function() getAuthToken;
  final http.Client _client;

  CloudPersonRepository({
    required this.baseUrl,
    required this.getAuthToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        'authorization': 'Bearer ${getAuthToken()}',
      };

  @override
  Future<List<Person>> getAll() async {
    final uri = Uri.parse('$baseUrl/api/v1/persons');
    final res = await _client.get(uri, headers: _headers);
    if (res.statusCode != 200) return [];
    final list = jsonDecode(res.body) as List<dynamic>? ?? [];
    return list.map((json) {
      final map = json as Map<String, dynamic>;
      return Person(
        id: map['id'] as String,
        name: map['name'] as String,
        phone: map['phone'] as String?,
        email: map['email'] as String?,
        notes: map['notes'] as String?,
      );
    }).toList();
  }

  @override
  Future<Person?> getById(String id) async {
    final uri = Uri.parse('$baseUrl/api/v1/persons/$id');
    final res = await _client.get(uri, headers: _headers);
    if (res.statusCode != 200) return null;
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return Person(
      id: map['id'] as String,
      name: map['name'] as String,
      phone: map['phone'] as String?,
      email: map['email'] as String?,
      notes: map['notes'] as String?,
    );
  }

  @override
  Future<void> save(Person person) async {
    final uri = Uri.parse('$baseUrl/api/v1/persons');
    await _client.post(
      uri,
      headers: _headers,
      body: jsonEncode({
        'id': person.id,
        'name': person.name,
        'phone': person.phone,
        'email': person.email,
        'notes': person.notes,
      }),
    );
  }

  @override
  Future<void> delete(String id) async {
    final uri = Uri.parse('$baseUrl/api/v1/persons/$id');
    await _client.delete(uri, headers: _headers);
  }
}

class CloudWorkspaceRepository implements IWorkspaceRepository {
  final String baseUrl;
  final String Function() getAuthToken;
  final http.Client _client;

  CloudWorkspaceRepository({
    required this.baseUrl,
    required this.getAuthToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        'authorization': 'Bearer ${getAuthToken()}',
      };

  @override
  Future<List<Workspace>> getAll() async {
    final uri = Uri.parse('$baseUrl/api/v1/workspaces');
    final res = await _client.get(uri, headers: _headers);
    if (res.statusCode != 200) return [];
    final list = jsonDecode(res.body) as List<dynamic>? ?? [];
    return list.map((json) {
      final map = json as Map<String, dynamic>;
      return Workspace(
        id: map['id'] as String,
        name: map['name'] as String,
        type: WorkspaceType.values.byName(map['type'] as String? ?? 'personal'),
        color: map['color'] as String? ?? '#0F766E',
        description: map['description'] as String?,
      );
    }).toList();
  }

  @override
  Future<Workspace?> getById(String id) async {
    final uri = Uri.parse('$baseUrl/api/v1/workspaces/$id');
    final res = await _client.get(uri, headers: _headers);
    if (res.statusCode != 200) return null;
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return Workspace(
      id: map['id'] as String,
      name: map['name'] as String,
      type: WorkspaceType.values.byName(map['type'] as String? ?? 'personal'),
      color: map['color'] as String? ?? '#0F766E',
      description: map['description'] as String?,
    );
  }

  @override
  Future<void> save(Workspace workspace) async {
    final uri = Uri.parse('$baseUrl/api/v1/workspaces');
    await _client.post(
      uri,
      headers: _headers,
      body: jsonEncode({
        'id': workspace.id,
        'name': workspace.name,
        'type': workspace.type.name,
        'color': workspace.color,
        'description': workspace.description,
      }),
    );
  }

  @override
  Future<void> delete(String id) async {
    final uri = Uri.parse('$baseUrl/api/v1/workspaces/$id');
    await _client.delete(uri, headers: _headers);
  }
}
