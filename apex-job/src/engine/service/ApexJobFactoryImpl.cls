public virtual class ApexJobFactoryImpl implements ApexJobFactory {
  private static ApexJobLogger loggerInstance;
  private static JobSelector selectorInstance;
  private static JobRepository repositoryInstance;
  private static JobExecutorSpawner spawnerInstance;
  private static JobExecutorService executorServiceInstance;
  private static JobExecutorFinalizerAttacher finalizerAttacherInstance;
  private static ExecutorLease executorLeaseInstance;
  private static ApexJobConfigService configServiceInstance;
  private static BusinessHoursService businessHoursServiceInstance;
  private static LimitService limitServiceInstance;
  private static ChunkSizeCalculator chunkSizeCalculatorInstance;
  private static JobRequestArgumentParser argumentParserInstance;

  public ApexJobLogger getLogger() {
    if (ApexJobFactoryImpl.loggerInstance == null) {
      ApexJobFactoryImpl.loggerInstance = this.newLogger();
    }
    return ApexJobFactoryImpl.loggerInstance;
  }

  public ApexJobLogger newLogger() {
    return new ApexJobLoggerResolver(new ApexJobLoggerImpl()).resolve(this.getConfigService().getLoggerClassName());
  }

  public void adoptLogger(final ApexJobLogger carried) {
    ApexJobFactoryImpl.loggerInstance = carried;
  }

  public JobSelector getSelector() {
    if (ApexJobFactoryImpl.selectorInstance == null) {
      ApexJobFactoryImpl.selectorInstance = new JobSelectorImpl();
    }
    return ApexJobFactoryImpl.selectorInstance;
  }

  public JobRepository getRepository() {
    if (ApexJobFactoryImpl.repositoryInstance == null) {
      ApexJobFactoryImpl.repositoryInstance = new JobRepositoryImpl();
    }
    return ApexJobFactoryImpl.repositoryInstance;
  }

  public virtual JobExecutorSpawner getSpawner() {
    if (ApexJobFactoryImpl.spawnerInstance == null) {
      ApexJobFactoryImpl.spawnerInstance = new JobExecutorQueueableSpawner();
    }
    return ApexJobFactoryImpl.spawnerInstance;
  }

  public JobExecutorService getExecutorService() {
    if (ApexJobFactoryImpl.executorServiceInstance == null) {
      ApexJobFactoryImpl.executorServiceInstance = new JobExecutorServiceImpl();
    }
    return ApexJobFactoryImpl.executorServiceInstance;
  }

  public JobExecutorFinalizerAttacher getFinalizerAttacher() {
    if (ApexJobFactoryImpl.finalizerAttacherInstance == null) {
      ApexJobFactoryImpl.finalizerAttacherInstance = new JobExecutorFinalizerAttacherImpl();
    }
    return ApexJobFactoryImpl.finalizerAttacherInstance;
  }

  public ExecutorLease getExecutorLease() {
    if (ApexJobFactoryImpl.executorLeaseInstance == null) {
      ApexJobFactoryImpl.executorLeaseInstance = new ExecutorLeaseImpl();
    }
    return ApexJobFactoryImpl.executorLeaseInstance;
  }

  public ApexJobConfigService getConfigService() {
    if (ApexJobFactoryImpl.configServiceInstance == null) {
      ApexJobFactoryImpl.configServiceInstance = new ApexJobConfigServiceImpl();
    }
    return ApexJobFactoryImpl.configServiceInstance;
  }

  public BusinessHoursService getBusinessHoursService() {
    if (ApexJobFactoryImpl.businessHoursServiceInstance == null) {
      ApexJobFactoryImpl.businessHoursServiceInstance = new BusinessHoursServiceImpl();
    }
    return ApexJobFactoryImpl.businessHoursServiceInstance;
  }

  public LimitService getLimitService() {
    if (ApexJobFactoryImpl.limitServiceInstance == null) {
      ApexJobFactoryImpl.limitServiceInstance = new LimitServiceImpl();
    }
    return ApexJobFactoryImpl.limitServiceInstance;
  }

  public ChunkSizeCalculator getChunkSizeCalculator() {
    if (ApexJobFactoryImpl.chunkSizeCalculatorInstance == null) {
      ApexJobFactoryImpl.chunkSizeCalculatorInstance = new AdaptiveChunkCalculator();
    }
    return ApexJobFactoryImpl.chunkSizeCalculatorInstance;
  }

  public virtual ConsumptionLearner getConsumptionLearner(final JobDescription__c jobDescription) {
    return new AdaptiveConsumptionLearner(jobDescription);
  }

  public JobRequestArgumentParser getArgumentParser() {
    if (ApexJobFactoryImpl.argumentParserInstance == null) {
      ApexJobFactoryImpl.argumentParserInstance = new JobRequestArgumentParser();
    }
    return ApexJobFactoryImpl.argumentParserInstance;
  }
}
