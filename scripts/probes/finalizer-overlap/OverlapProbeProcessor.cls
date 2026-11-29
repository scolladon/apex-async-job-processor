public without sharing class OverlapProbeProcessor implements ApexJob {
  public static final String MARKER = 'OverlapProbe:';
  private static final Integer BURN_MS = 7000;

  public ApexJobResult execute(final ApexJobContext context) {
    final List<Account> accounts = new List<Account>();
    for (Object argument : context.arguments) {
      accounts.add(new Account(Name = MARKER + String.valueOf(argument) + ':' + System.currentTimeMillis()));
    }
    insert as system accounts;
    return new ApexJobResult(ApexJobStatus.SUCCESS);
  }

  public static void burnOnExecutionStamp(final List<JobDescription__c> rows, final Map<Id, JobDescription__c> oldRows) {
    for (JobDescription__c row : rows) {
      if (row.LastExecutionDateTime__c != oldRows.get(row.Id).LastExecutionDateTime__c) {
        burn();
        return;
      }
    }
  }

  private static void burn() {
    final Long deadline = System.currentTimeMillis() + BURN_MS;
    Long spins = 0;
    while (System.currentTimeMillis() < deadline) {
      spins++;
    }
  }
}
