import 'validator.dart';

class EntityValidators {
  static const Set<String> allowedTransactionTypes = {
    'income',
    'expense',
    'debtGiven',
    'debtReceived',
    'repaymentGiven',
    'repaymentReceived',
    'transfer',
    'sharedExpense',
    'rentPayment',
    'invoicePayment',
    'deposit',
    'refund',
    'adjustment',
  };

  static const Set<String> allowedTransactionStatuses = {
    'draft',
    'confirmed',
    'partiallySettled',
    'settled',
    'cancelled',
  };

  static const Set<String> allowedPaymentMethods = {
    'cash',
    'bankTransfer',
    'card',
    'mobileWallet',
    'cheque',
    'other',
    'unknown',
  };

  static const Set<String> allowedPartyRoles = {
    'payer',
    'recipient',
    'participant',
  };

  static const Set<String> allowedSplitMethods = {
    'equal',
    'unequal',
    'percentage',
    'custom',
  };

  static const Set<String> allowedBillCategories = {
    'rent',
    'electricity',
    'internet',
    'gas',
    'groceries',
    'cleaning',
    'water',
    'other',
  };

  static const Set<String> allowedBillFrequencies = {
    'monthly',
    'biweekly',
    'weekly',
  };

  static const Set<String> allowedReminderStatuses = {
    'scheduled',
    'due',
    'dispatched',
    'cancelled',
  };

  static const int maxAmountPaisa = 99999999999;
  static const int minAmountPaisa = -99999999999;

  /// Validate Person entity payload
  static ValidationResult validatePerson(Map<String, dynamic> data) {
    final result = ValidationResult();

    // ID
    final id = data['id'] as String?;
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', id);
    }

    // Workspace ID
    final workspaceId = data['workspace_id'] as String?;
    if (!Validator.isValidUuid(workspaceId)) {
      result.addError('workspace_id', 'must be a valid UUID v4', workspaceId);
    }

    // Name
    final name = (data['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) {
      result.addError('name', 'cannot be empty', name);
    } else if (name.length > 200) {
      result.addError('name', 'max length is 200 characters', name.length);
    }

    // Email
    final email = data['email'] as String?;
    if (email != null &&
        email.trim().isNotEmpty &&
        !Validator.isValidEmail(email)) {
      result.addError('email', 'must be a valid email address', email);
    }

    // Phone
    final phone = data['phone'] as String?;
    if (phone != null &&
        phone.trim().isNotEmpty &&
        !Validator.isValidPhone(phone)) {
      result.addError('phone', 'must be a valid phone number (E.164)', phone);
    }

    return result;
  }

  /// Validate LedgerTransaction entity payload
  static ValidationResult validateTransaction(Map<String, dynamic> data) {
    final result = ValidationResult();

    // ID
    final id = data['id'] as String?;
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', id);
    }

    // Workspace ID
    final workspaceId = data['workspace_id'] as String?;
    if (!Validator.isValidUuid(workspaceId)) {
      result.addError('workspace_id', 'must be a valid UUID v4', workspaceId);
    }

    // Description
    final description = (data['description'] as String?)?.trim() ?? '';
    if (description.isEmpty) {
      result.addError('description', 'cannot be empty', description);
    } else if (description.length > 500) {
      result.addError(
        'description',
        'max length is 500 characters',
        description.length,
      );
    }

    // Amount Paisa (64-bit integer, non-zero)
    final amountPaisa = data['amount_paisa'];
    if (amountPaisa == null || amountPaisa is! int) {
      result.addError(
        'amount_paisa',
        'must be a valid integer paisa value',
        amountPaisa,
      );
    } else {
      if (amountPaisa == 0) {
        result.addError('amount_paisa', 'cannot be zero', amountPaisa);
      }
      if (amountPaisa > maxAmountPaisa || amountPaisa < minAmountPaisa) {
        result.addError(
          'amount_paisa',
          'out of allowed currency bounds',
          amountPaisa,
        );
      }
    }

    // Type
    final type = data['type'] as String?;
    if (type == null || !allowedTransactionTypes.contains(type)) {
      result.addError(
        'type',
        'must be one of: ${allowedTransactionTypes.join(", ")}',
        type,
      );
    }

    // Date
    final date = Validator.parseIsoDateTime(data['date']);
    if (date == null) {
      result.addError(
        'date',
        'must be a valid ISO-8601 date-time',
        data['date'],
      );
    }

    // Status
    final status = data['status'] as String? ?? 'confirmed';
    if (!allowedTransactionStatuses.contains(status)) {
      result.addError(
        'status',
        'must be one of: ${allowedTransactionStatuses.join(", ")}',
        status,
      );
    }

    // Payment Method
    final method = data['payment_method'] as String?;
    if (method != null && !allowedPaymentMethods.contains(method)) {
      result.addError(
        'payment_method',
        'must be one of: ${allowedPaymentMethods.join(", ")}',
        method,
      );
    }

    // Parties (optional collection)
    final parties = data['parties'];
    if (parties != null) {
      if (parties is! List) {
        result.addError('parties', 'must be a list of party objects', parties);
      } else {
        for (int i = 0; i < parties.length; i++) {
          final p = parties[i];
          if (p is! Map) {
            result.addError('parties[$i]', 'must be an object', p);
            continue;
          }
          final personId = p['person_id'] as String?;
          if (!Validator.isValidUuid(personId)) {
            result.addError(
              'parties[$i].person_id',
              'must be a valid UUID v4',
              personId,
            );
          }
          final role = p['role'] as String?;
          if (role == null || !allowedPartyRoles.contains(role)) {
            result.addError(
              'parties[$i].role',
              'must be one of: ${allowedPartyRoles.join(", ")}',
              role,
            );
          }
          final amountPaisa = p['amount_paisa'];
          if (amountPaisa != null && (amountPaisa is! int || amountPaisa < 0)) {
            result.addError(
              'parties[$i].amount_paisa',
              'must be a non-negative integer paisa',
              amountPaisa,
            );
          }
        }
      }
    }

    return result;
  }

  /// Validate SharedExpense payload with Largest Remainder sum verification
  static ValidationResult validateSharedExpense(Map<String, dynamic> data) {
    final result = ValidationResult();

    // ID
    final id = data['id'] as String?;
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', id);
    }

    // Description
    final description = (data['description'] as String?)?.trim() ?? '';
    if (description.isEmpty) {
      result.addError('description', 'cannot be empty', description);
    }

    // Total Paisa (> 0)
    final totalPaisa = data['total_paisa'];
    if (totalPaisa == null || totalPaisa is! int || totalPaisa <= 0) {
      result.addError(
        'total_paisa',
        'must be a positive integer paisa',
        totalPaisa,
      );
    }

    // Split Method
    final splitMethod = data['split_method'] as String?;
    if (splitMethod == null || !allowedSplitMethods.contains(splitMethod)) {
      result.addError(
        'split_method',
        'must be one of: ${allowedSplitMethods.join(", ")}',
        splitMethod,
      );
    }

    // Date
    final date = Validator.parseIsoDateTime(data['date']);
    if (date == null) {
      result.addError(
        'date',
        'must be a valid ISO-8601 date-time',
        data['date'],
      );
    }

    // Participants & Sum Verification
    final participants = data['participants'];
    if (participants == null || participants is! List || participants.isEmpty) {
      result.addError(
        'participants',
        'at least one participant is required',
        participants,
      );
    } else if (totalPaisa is int && totalPaisa > 0) {
      int sumShares = 0;
      for (int i = 0; i < participants.length; i++) {
        final p = participants[i];
        if (p is Map) {
          final personId = p['person_id'] as String?;
          if (!Validator.isValidUuid(personId)) {
            result.addError(
              'participants[$i].person_id',
              'must be a valid UUID v4',
              personId,
            );
          }
          final share = p['assigned_share_paisa'];
          if (share == null || share is! int || share < 0) {
            result.addError(
              'participants[$i].assigned_share_paisa',
              'must be non-negative integer paisa',
              share,
            );
          } else {
            sumShares += share;
          }
        } else {
          result.addError('participants[$i]', 'must be an object', p);
        }
      }

      // Check sum of shares equals total down to exact single paisa
      if (sumShares != totalPaisa) {
        result.addError(
          'participants',
          'sum of assigned shares ($sumShares paisa) must equal total ($totalPaisa paisa)',
          sumShares,
        );
      }
    }

    return result;
  }

  /// Validate Settlement payload
  static ValidationResult validateSettlement(Map<String, dynamic> data) {
    final result = ValidationResult();

    final id = data['id'] as String?;
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', id);
    }

    final fromPersonId = data['from_person_id'] as String?;
    final toPersonId = data['to_person_id'] as String?;

    if (!Validator.isValidUuid(fromPersonId)) {
      result.addError(
        'from_person_id',
        'must be a valid UUID v4',
        fromPersonId,
      );
    }
    if (!Validator.isValidUuid(toPersonId)) {
      result.addError('to_person_id', 'must be a valid UUID v4', toPersonId);
    }

    if (fromPersonId != null &&
        toPersonId != null &&
        fromPersonId == toPersonId) {
      result.addError(
        'to_person_id',
        'payer and recipient cannot be the same person',
        toPersonId,
      );
    }

    final amountPaisa = data['amount_paisa'];
    if (amountPaisa == null || amountPaisa is! int || amountPaisa <= 0) {
      result.addError(
        'amount_paisa',
        'must be a positive integer paisa value',
        amountPaisa,
      );
    }

    return result;
  }

  /// Validate CategoryBudget payload
  static ValidationResult validateCategoryBudget(Map<String, dynamic> data) {
    final result = ValidationResult();

    final id = data['id'] as String?;
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', id);
    }

    final category = (data['category'] as String?)?.trim() ?? '';
    if (category.isEmpty) {
      result.addError('category', 'cannot be empty', category);
    }

    final month = data['month'];
    if (month == null || month is! int || month < 1 || month > 12) {
      result.addError('month', 'must be an integer between 1 and 12', month);
    }

    final year = data['year'];
    if (year == null || year is! int || year < 2020 || year > 2100) {
      result.addError('year', 'must be an integer between 2020 and 2100', year);
    }

    final limitPaisa = data['limit_paisa'];
    if (limitPaisa == null || limitPaisa is! int || limitPaisa <= 0) {
      result.addError(
        'limit_paisa',
        'must be a positive integer paisa limit',
        limitPaisa,
      );
    }

    final alertThreshold = data['alert_threshold'];
    if (alertThreshold != null) {
      final numThreshold = alertThreshold is num
          ? alertThreshold.toDouble()
          : null;
      if (numThreshold == null || numThreshold < 0.0 || numThreshold > 1.0) {
        result.addError(
          'alert_threshold',
          'must be a float between 0.0 and 1.0',
          alertThreshold,
        );
      }
    }

    return result;
  }

  /// Validate RecurringBill payload
  static ValidationResult validateRecurringBill(Map<String, dynamic> data) {
    final result = ValidationResult();

    final id = data['id'] as String?;
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', id);
    }

    final title = (data['title'] as String?)?.trim() ?? '';
    if (title.isEmpty) {
      result.addError('title', 'cannot be empty', title);
    }

    final category = data['category'] as String?;
    if (category == null || !allowedBillCategories.contains(category)) {
      result.addError(
        'category',
        'must be one of: ${allowedBillCategories.join(", ")}',
        category,
      );
    }

    final totalPaisa = data['total_paisa'];
    if (totalPaisa == null || totalPaisa is! int || totalPaisa <= 0) {
      result.addError(
        'total_paisa',
        'must be a positive integer paisa',
        totalPaisa,
      );
    }

    final dueDay = data['due_day'];
    if (dueDay == null || dueDay is! int || dueDay < 1 || dueDay > 31) {
      result.addError(
        'due_day',
        'must be an integer day between 1 and 31',
        dueDay,
      );
    }

    final frequency = data['frequency'] as String? ?? 'monthly';
    if (!allowedBillFrequencies.contains(frequency)) {
      result.addError(
        'frequency',
        'must be one of: ${allowedBillFrequencies.join(", ")}',
        frequency,
      );
    }

    return result;
  }

  /// Validate Reminder payload
  static ValidationResult validateReminder(Map<String, dynamic> data) {
    final result = ValidationResult();

    final id = data['id'] as String?;
    if (!Validator.isValidUuid(id)) {
      result.addError('id', 'must be a valid UUID v4', id);
    }

    final recipientName = (data['recipient_name'] as String?)?.trim() ?? '';
    if (recipientName.isEmpty) {
      result.addError('recipient_name', 'cannot be empty', recipientName);
    }

    final amountPaisa = data['amount_paisa'];
    if (amountPaisa == null || amountPaisa is! int || amountPaisa <= 0) {
      result.addError(
        'amount_paisa',
        'must be a positive integer paisa',
        amountPaisa,
      );
    }

    final scheduledDate = Validator.parseIsoDateTime(data['scheduled_date']);
    if (scheduledDate == null) {
      result.addError(
        'scheduled_date',
        'must be a valid ISO-8601 date-time',
        data['scheduled_date'],
      );
    }

    final status = data['status'] as String? ?? 'scheduled';
    if (!allowedReminderStatuses.contains(status)) {
      result.addError(
        'status',
        'must be one of: ${allowedReminderStatuses.join(", ")}',
        status,
      );
    }

    return result;
  }
}
