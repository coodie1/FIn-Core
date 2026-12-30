import 'package:flutter/widgets.dart';

/// Stable widget keys for explicit targeting in tests and QA automation.
abstract final class SharedWorkspaceKeys {
  static const Key dashboard = Key('shared_workspace_dashboard');
  static const Key header = Key('shared_workspace_header');
  static const Key workspaceSelectorButton = Key('shared_workspace_selector_btn');
  static const Key monthSelectorButton = Key('shared_workspace_month_btn');
  static const Key expensesTabButton = Key('shared_workspace_tab_expenses');
  static const Key roommatesTabButton = Key('shared_workspace_tab_roommates');
  static const Key expenseSummaryCard = Key('shared_workspace_expense_summary');
  static const Key roommatesSummaryCard = Key('shared_workspace_roommates_summary');
  static const Key addExpenseButton = Key('shared_workspace_add_expense_btn');
  static const Key settleUpButton = Key('shared_workspace_settle_up_btn');
  static const Key bubbleListToggle = Key('shared_workspace_list_toggle_btn');
  static const Key emptyAddExpenseButton = Key('shared_workspace_empty_add_btn');

  static Key expenseBubble(String id) => Key('sw_expense_bubble_$id');
  static Key roommateBubble(String id) => Key('sw_roommate_bubble_$id');
  static Key workspaceOption(String name) => Key('sw_workspace_option_$name');
}
