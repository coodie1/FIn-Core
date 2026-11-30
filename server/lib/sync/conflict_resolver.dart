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
    'members',
    'share_paisa',
    'is_paid',
    'paid_date',
    'payment_method',
    'due_day',
    'next_due_date',
    'frequency',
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

  static const Set<String> _ignoredAuditKeys = {
    'version',
    'server_version',
    'id',
    'workspace_id',
    'created_at',
    'created_by',
    'updated_at',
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
      if (_ignoredAuditKeys.contains(key)) {
        return;
      }

      final serverValue = serverState[key];

      if (_valuesEquivalent(key, serverValue, clientValue)) {
        // Same semantic value, no conflict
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
        // Safe metadata field -- client wins (normalize cleared notes to null)
        merged[key] =
            key == 'notes' ? _normalizeOptionalText(clientValue) : clientValue;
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

  static bool _valuesEquivalent(String key, dynamic a, dynamic b) {
    if (a == b) return true;
    if (key == 'currency_code' &&
        (a == null || a == 'PKR') &&
        (b == null || b == 'PKR')) {
      return true;
    }
    if (key == 'reference_note' || key == 'notes') {
      return _normalizeOptionalText(a) == _normalizeOptionalText(b);
    }
    if (key == 'next_due_date' || key == 'paid_date' || key == 'date') {
      final da = key == 'next_due_date'
          ? _tryParseCalendarDateUtc(a)
          : _tryParseDate(a);
      final db = key == 'next_due_date'
          ? _tryParseCalendarDateUtc(b)
          : _tryParseDate(b);
      if (da != null && db != null) {
        if (key == 'next_due_date') {
          return da.year == db.year && da.month == db.month && da.day == db.day;
        }
        return da.toUtc() == db.toUtc();
      }
    }
    if (key == 'members' && a is List && b is List) {
      return _membersListsEquivalent(a, b);
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (int i = 0; i < a.length; i++) {
        if (!_valuesEquivalent(key, a[i], b[i])) return false;
      }
      return true;
    }
    if (a is Map && b is Map) {
      final allKeys = {
        ...a.keys.map((k) => k.toString()),
        ...b.keys.map((k) => k.toString()),
      };
      for (final subKey in allKeys) {
        final va = a[subKey];
        final vb = b[subKey];
        if (subKey == 'is_paid' && (va ?? false) == (vb ?? false)) continue;
        if (!_valuesEquivalent(subKey, va, vb)) return false;
      }
      return true;
    }
    return false;
  }

  static bool _membersListsEquivalent(List a, List b) {
    if (a.length != b.length) return false;
    final normA = a.map(_canonicalMemberForSort).toList();
    final normB = b.map(_canonicalMemberForSort).toList();
    normA.sort(_compareCanonicalMembers);
    normB.sort(_compareCanonicalMembers);
    for (int i = 0; i < normA.length; i++) {
      final ma = normA[i];
      final mb = normB[i];
      if (ma['person_id'] != mb['person_id'] ||
          ma['share_paisa'] != mb['share_paisa'] ||
          ma['currency_code'] != mb['currency_code'] ||
          ma['is_paid'] != mb['is_paid'] ||
          ma['paid_date'] != mb['paid_date'] ||
          ma['payment_method'] != mb['payment_method'] ||
          ma['reference_note'] != mb['reference_note']) {
        return false;
      }
    }
    return true;
  }

  static Map<String, dynamic> _canonicalMemberForSort(dynamic raw) {
    if (raw is! Map) {
      return {'person_id': raw?.toString() ?? ''};
    }
    final paidDate = _tryParseDate(raw['paid_date'])?.toUtc().toIso8601String();
    return {
      'person_id': raw['person_id']?.toString() ?? '',
      'share_paisa': raw['share_paisa'],
      'currency_code': raw['currency_code']?.toString() ?? 'PKR',
      'is_paid': raw['is_paid'] == true,
      'paid_date': paidDate,
      'payment_method': _normalizeOptionalText(raw['payment_method']),
      'reference_note': _normalizeOptionalText(raw['reference_note']),
    };
  }

  static int _compareCanonicalMembers(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    final pCmp = (a['person_id'] as String).compareTo(b['person_id'] as String);
    if (pCmp != 0) return pCmp;
    final sCmp = ((a['share_paisa'] as num?) ?? 0)
        .compareTo((b['share_paisa'] as num?) ?? 0);
    if (sCmp != 0) return sCmp;
    final paidCmp =
        (a['is_paid'] == true ? 1 : 0).compareTo(b['is_paid'] == true ? 1 : 0);
    if (paidCmp != 0) return paidCmp;
    final cCmp = (a['currency_code']?.toString() ?? '')
        .compareTo(b['currency_code']?.toString() ?? '');
    if (cCmp != 0) return cCmp;
    final pdCmp = (a['paid_date']?.toString() ?? '')
        .compareTo(b['paid_date']?.toString() ?? '');
    if (pdCmp != 0) return pdCmp;
    final mCmp = (a['payment_method']?.toString() ?? '')
        .compareTo(b['payment_method']?.toString() ?? '');
    if (mCmp != 0) return mCmp;
    return (a['reference_note']?.toString() ?? '')
        .compareTo(b['reference_note']?.toString() ?? '');
  }

  static String? _normalizeOptionalText(dynamic value) {
    if (value == null) return null;
    final s = value.toString().trim();
    return s.isEmpty ? null : s;
  }

  static DateTime? _tryParseCalendarDateUtc(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) {
      if (!v.isUtc &&
          v.hour == 0 &&
          v.minute == 0 &&
          v.second == 0 &&
          v.millisecond == 0 &&
          v.microsecond == 0) {
        return DateTime.utc(v.year, v.month, v.day);
      }
      final utc = v.toUtc();
      return DateTime.utc(utc.year, utc.month, utc.day);
    }
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    final literalMidnight = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})(?:[T ]00:00:00(?:\.0+)?(?:Z|[+-]\d{2}:?\d{2})?)?$',
    ).firstMatch(s);
    if (literalMidnight != null) {
      return DateTime.utc(
        int.parse(literalMidnight.group(1)!),
        int.parse(literalMidnight.group(2)!),
        int.parse(literalMidnight.group(3)!),
      );
    }
    final parsed = _tryParseDate(s);
    if (parsed == null) return null;
    return DateTime.utc(parsed.year, parsed.month, parsed.day);
  }

  static DateTime? _tryParseDate(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return v.toUtc();
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    final dateOnly = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
    if (dateOnly != null) {
      return DateTime.utc(
        int.parse(dateOnly.group(1)!),
        int.parse(dateOnly.group(2)!),
        int.parse(dateOnly.group(3)!),
      );
    }
    return DateTime.tryParse(s)?.toUtc();
  }
}
