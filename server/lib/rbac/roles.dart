enum WorkspaceRole {
  owner,
  admin,
  editor,
  viewer;

  static WorkspaceRole? fromString(String? role) {
    if (role == null) return null;
    switch (role.toLowerCase()) {
      case 'owner':
        return WorkspaceRole.owner;
      case 'admin':
        return WorkspaceRole.admin;
      case 'editor':
        return WorkspaceRole.editor;
      case 'viewer':
        return WorkspaceRole.viewer;
      default:
        return null;
    }
  }

  bool canPerform(Permission permission) {
    return RolePermissions.hasPermission(this, permission);
  }
}

enum Permission {
  viewWorkspace,
  manageTransactions,
  managePersons,
  manageSharedExpenses,
  manageSettlements,
  manageBudgets,
  manageRecurringBills,
  manageReminders,
  exportReports,
  inviteMembers,
  changeRoles,
  removeMembers,
  editSettings,
  deleteWorkspace,
  transferOwnership,
  viewAuditLog;
}

class RolePermissions {
  static const Map<WorkspaceRole, Set<Permission>> _matrix = {
    WorkspaceRole.owner: {
      Permission.viewWorkspace,
      Permission.manageTransactions,
      Permission.managePersons,
      Permission.manageSharedExpenses,
      Permission.manageSettlements,
      Permission.manageBudgets,
      Permission.manageRecurringBills,
      Permission.manageReminders,
      Permission.exportReports,
      Permission.inviteMembers,
      Permission.changeRoles,
      Permission.removeMembers,
      Permission.editSettings,
      Permission.deleteWorkspace,
      Permission.transferOwnership,
      Permission.viewAuditLog,
    },
    WorkspaceRole.admin: {
      Permission.viewWorkspace,
      Permission.manageTransactions,
      Permission.managePersons,
      Permission.manageSharedExpenses,
      Permission.manageSettlements,
      Permission.manageBudgets,
      Permission.manageRecurringBills,
      Permission.manageReminders,
      Permission.exportReports,
      Permission.inviteMembers,
      Permission.changeRoles,
      Permission.removeMembers,
      Permission.editSettings,
      Permission.viewAuditLog,
    },
    WorkspaceRole.editor: {
      Permission.viewWorkspace,
      Permission.manageTransactions,
      Permission.managePersons,
      Permission.manageSharedExpenses,
      Permission.manageSettlements,
      Permission.manageBudgets,
      Permission.manageRecurringBills,
      Permission.manageReminders,
      Permission.exportReports,
    },
    WorkspaceRole.viewer: {
      Permission.viewWorkspace,
      Permission.exportReports,
    },
  };

  static bool hasPermission(WorkspaceRole role, Permission permission) {
    return _matrix[role]?.contains(permission) ?? false;
  }

  static Set<Permission> permissionsFor(WorkspaceRole role) {
    return _matrix[role] ?? {};
  }
}
