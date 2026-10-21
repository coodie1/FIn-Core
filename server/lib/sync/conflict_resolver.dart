import 'sync_models.dart';

enum ResolutionType {
  accepted,
  merged,
  serverWins,
  rejected,
}

class ResolutionResult {
  final ResolutionType type;
  final Map<String, dynamic> finalData;
  final Map<String, dynamic>? conflictFields;
  final String? reason;

  ResolutionResult({
    required this.type,
    required this.finalData,
    this.conflictFields,
    this.reason,
  });
}

class ConflictResolver {
  // Fields that cannot be auto-merged (server authoritative)
  static const Set<String> financialFields = {
    'amount_paisa',
    'total_paisa',
    'assigned_share_paisa',
    'actual_contribution_paisa',
    'limit_paisa',
    'participants',
    'parties',
    'status',
  };

  // Fields that can be safely merged using Last-Write-Wins
  static const Set<String> mergeableMetadataFields = {
    'description',
    'notes',
    'category',
    'phone',
    'email',
    'name',
    'color',
    'title',
    'reason',
  };

  /// Resolve conflict between incoming client change and current server state
  static ResolutionResult resolve({
    required SyncChange clientChange,
    required Map<String, dynamic> serverState,
    required int currentServerVersion,
  }) {
    // 1. Delete wins
    final isDeletedOnServer = serverState['is_deleted'] == true;
    if (isDeletedOnServer) {
      return ResolutionResult(
        type: ResolutionType.rejected,
        finalData: serverState,
        reason: 'Entity has already been deleted on server.',
      );
    }

    final serverVersion = serverState['version'] as int? ?? 1;

    // 2. Clean match (client base version == server version)
    if (clientChange.clientVersion == serverVersion) {
      final updatedData = Map<String, dynamic>.from(serverState)..addAll(clientChange.data);
      updatedData['version'] = serverVersion + 1;
      return ResolutionResult(
        type: ResolutionType.accepted,
        finalData: updatedData,
      );
    }

    // 3. Version mismatch -- execute field-level merge algorithm
    final merged = Map<String, dynamic>.from(serverState);
    final conflictFields = <String, dynamic>{};
    bool hasFinancialConflict = false;

    clientChange.data.forEach((key, clientValue) {
      if (key == 'version' || key == 'server_version' || key == 'id' || key == 'workspace_id') {
        return;
      }

      final serverValue = serverState[key];

      if (serverValue == clientValue) {
        // Same value, no conflict
        return;
      }

      if (financialFields.contains(key)) {
        // Financial field conflict -- server wins unconditionally
        hasFinancialConflict = true;
        conflictFields[key] = {
          'client': clientValue,
          'server': serverValue,
          'rule': 'server_wins_financial',
        };
        merged[key] = serverValue;
      } else if (mergeableMetadataFields.contains(key)) {
        // Safe metadata field -- client wins
        merged[key] = clientValue;
      } else {
        // Other fields -- server wins
        conflictFields[key] = {
          'client': clientValue,
          'server': serverValue,
        };
        merged[key] = serverValue;
      }
    });

    merged['version'] = serverVersion + 1;

    if (hasFinancialConflict || conflictFields.isNotEmpty) {
      return ResolutionResult(
        type: ResolutionType.serverWins,
        finalData: merged,
        conflictFields: conflictFields,
        reason: hasFinancialConflict
            ? 'Financial amount conflict: server version takes precedence.'
            : 'Conflicting updates: non-mergeable fields retained server values.',
      );
    }

    return ResolutionResult(
      type: ResolutionType.merged,
      finalData: merged,
    );
  }
}
