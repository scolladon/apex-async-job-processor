public without sharing class BudgetProbeProcessor implements ApexJob {
  public ApexJobResult execute(final ApexJobContext context) {
    final List<Account> accounts = new List<Account>();
    for (Object argument : context.arguments) {
      accounts.add(new Account(Name = 'BudgetProbe:' + String.valueOf(argument)));
    }
    insert as system accounts;
    return new ApexJobResult(ApexJobStatus.SUCCESS);
  }
}
