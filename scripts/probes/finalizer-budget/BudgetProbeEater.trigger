trigger BudgetProbeEater on JobRequest__c(after update) {
  BudgetProbe.consumeInFinalizer();
}
