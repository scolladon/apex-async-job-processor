public inherited sharing class JobExecutorServiceImpl implements JobExecutorService {
  private static final String PROCESSING_QUEUEABLE_STATUS = 'Processing';
  private static final String QUEUEABLE_JOB_TYPE = 'Queueable';
  private static final List<String> ALIVE_QUEUEABLE_STATUSES = new List<String>{ 'Queued', 'Holding', 'Preparing', 'Processing' };

  private final ApexJobFactory factory;

  public JobExecutorServiceImpl() {
    this(new ApexJobFactoryImpl());
  }

  @TestVisible
  private JobExecutorServiceImpl(final ApexJobFactory factory) {
    this.factory = factory;
  }

  public Boolean isRunning(final Id jobExecutorToExclude) {
    return this.factory.getExecutorLease().isHeldByOtherThan(jobExecutorToExclude) || this.isProcessing(jobExecutorToExclude);
  }

  public Boolean isProcessing(final Id jobExecutorToExclude) {
    final Integer asyncApexJobExecutorCount = [
      SELECT COUNT()
      FROM AsyncApexJob
      WHERE Status = :PROCESSING_QUEUEABLE_STATUS AND JobType = :QUEUEABLE_JOB_TYPE AND ApexClass.Name = :AsyncApexJobExecutor.class.getName() AND Id != :jobExecutorToExclude
      WITH SYSTEM_MODE
    ];
    return asyncApexJobExecutorCount > 0;
  }

  public Boolean isAlive(final Id jobExecutorToExclude) {
    final Integer aliveExecutorCount = [
      SELECT COUNT()
      FROM AsyncApexJob
      WHERE Status IN :ALIVE_QUEUEABLE_STATUSES AND JobType = :QUEUEABLE_JOB_TYPE AND ApexClass.Name = :AsyncApexJobExecutor.class.getName() AND Id != :jobExecutorToExclude
      WITH SYSTEM_MODE
    ];
    return aliveExecutorCount > 0;
  }
}
