// Stands in for a subscriber trigger that spends the Finalizer's DML budget.
// The anchor Account's NumberOfEmployees = DML statements left to the engine after the trigger.
public without sharing class BudgetProbe {
  public static void consumeInFinalizer() {
    if (!String.valueOf(Request.getCurrent().getQuiddity()).contains('FINALIZER')) {
      return;
    }
    final Account anchor = [SELECT Id, NumberOfEmployees FROM Account WHERE Name = 'BudgetProbe:anchor' WITH SYSTEM_MODE LIMIT 1];
    final Integer stopAt = Limits.getLimitDmlStatements() - anchor.NumberOfEmployees;
    System.debug(LoggingLevel.ERROR, 'BUDGET_PROBE before=' + Limits.getDmlStatements() + ' stopAt=' + stopAt);
    consumeUntil(anchor, stopAt);
    System.debug(LoggingLevel.ERROR, 'BUDGET_PROBE after=' + Limits.getDmlStatements() + '/' + Limits.getLimitDmlStatements());
  }

  private static void consumeUntil(final Account anchor, final Integer stopAt) {
    while (Limits.getDmlStatements() < stopAt) {
      update as system anchor;
    }
  }
}
