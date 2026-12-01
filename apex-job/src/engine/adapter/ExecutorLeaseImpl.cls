public without sharing class ExecutorLeaseImpl implements ExecutorLease {
  private static final String LEASE_SKIPPED_LOG_PREFIX = 'AsyncJob: executor lease skipped, no DML left for job ';
  private static final String LEASE_HOLD_FAILED_LOG_PREFIX = 'AsyncJob: executor lease hold failed for job ';
  private static final String LEASE_RELEASE_FAILED_LOG_PREFIX = 'AsyncJob: executor lease release failed for job ';

  private final ApexJobFactory factory;

  public ExecutorLeaseImpl() {
    this(new ApexJobFactoryImpl());
  }

  @TestVisible
  private ExecutorLeaseImpl(final ApexJobFactory factory) {
    this.factory = factory;
  }

  public Boolean isHeldByOtherThan(final Id executorJobId) {
    final ApexJobConfig__c config = this.factory.getConfigService().getConfig();
    if (config?.ExecutorLeaseJobId__c == null) {
      return false;
    }
    return Id.valueOf(config.ExecutorLeaseJobId__c) != executorJobId && this.isFresh(config.ExecutorLeaseSince__c);
  }

  public void holdFor(final Id queueableJobId) {
    final ApexJobConfig__c config = this.factory.getConfigService().getConfig();
    if (config?.Id == null) {
      return; // no org default: the engine cannot be enabled without it
    }
    if (this.skipsWithoutDmlRoom(queueableJobId)) {
      return;
    }
    try {
      update as system new ApexJobConfig__c(Id = config.Id, ExecutorLeaseJobId__c = queueableJobId, ExecutorLeaseSince__c = System.now());
    } catch (Exception e) {
      // a throw here would roll back every chunk this Queueable completed
      this.factory.getLogger().error(LEASE_HOLD_FAILED_LOG_PREFIX + queueableJobId + ': ' + e.getTypeName() + ': ' + e.getMessage());
    }
  }

  public void releaseFor(final Id parentJobId) {
    final ApexJobConfig__c config = this.factory.getConfigService().getConfig();
    if (!this.names(config, parentJobId)) {
      return; // a yielding executor never frees another job's lease
    }
    // a DML past the limit is uncatchable and would roll back the whole Finalizer: the lease expires instead
    if (this.skipsWithoutDmlRoom(parentJobId)) {
      return;
    }
    try {
      update as system new ApexJobConfig__c(Id = config.Id, ExecutorLeaseJobId__c = null, ExecutorLeaseSince__c = null);
    } catch (Exception e) {
      this.factory.getLogger().error(LEASE_RELEASE_FAILED_LOG_PREFIX + parentJobId + ': ' + e.getTypeName() + ': ' + e.getMessage());
    }
  }

  private Boolean skipsWithoutDmlRoom(final Id jobId) {
    if (this.factory.getLimitService().hasDmlRoom()) {
      return false;
    }
    this.factory.getLogger().error(LEASE_SKIPPED_LOG_PREFIX + jobId);
    return true;
  }

  private Boolean isFresh(final Datetime since) {
    // apex-mutation-testing disable next-line BoundaryCondition: unreachable: the operators differ only on a same-millisecond tie with a clock no test can pin
    return since > System.now().addMinutes(-ApexJobConstant.EXECUTOR_LEASE_GRACE_MINUTES);
  }

  private Boolean names(final ApexJobConfig__c config, final Id jobId) {
    return jobId != null && config?.ExecutorLeaseJobId__c != null && Id.valueOf(config.ExecutorLeaseJobId__c) == jobId;
  }
}
