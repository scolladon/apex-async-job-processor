public without sharing class ApexJobConfigServiceImpl implements ApexJobConfigService {
  private static final Integer MAX_ENQUEUE_DELAY_IN_MINUTES = 10;
  private static final Integer MIN_ENQUEUE_DELAY_IN_MINUTES = 0;

  private final ApexJobFactory factory;

  public ApexJobConfigServiceImpl() {
    this(new ApexJobFactoryImpl());
  }

  @TestVisible
  private ApexJobConfigServiceImpl(final ApexJobFactory factory) {
    this.factory = factory;
  }

  public Boolean isSystemEnabled() {
    return this.getConfig()?.Enabled__c == true;
  }

  public Integer getEnqueueDelayInMinutes() {
    Integer enqueueDelayInMinutes = ApexJobConstant.DEFAULT_IDLE_ENQUEUE_DELAY_IN_MINUTES;

    if (this.nowOutsideBusinessHours()) {
      enqueueDelayInMinutes = Integer.valueOf(this.getConfig()?.EnqueueDelayOutsideBusinessHours__c ?? ApexJobConstant.DEFAULT_IDLE_ENQUEUE_DELAY_IN_MINUTES);
    }

    // apex-mutation-testing disable next-line UnaryOperatorInsertion: a post-increment yields the prior value and the assignment then overwrites the variable
    enqueueDelayInMinutes = Math.max(Math.min(enqueueDelayInMinutes, MAX_ENQUEUE_DELAY_IN_MINUTES), MIN_ENQUEUE_DELAY_IN_MINUTES);

    return enqueueDelayInMinutes;
  }

  public String getLoggerClassName() {
    return this.getConfig()?.LoggerClassName__c;
  }

  public ApexJobConfig__c getConfig() {
    return ApexJobConfig__c.getOrgDefaults();
  }

  private Boolean nowOutsideBusinessHours() {
    return this.factory.getBusinessHoursService().isOutsideBusinessHours();
  }
}
