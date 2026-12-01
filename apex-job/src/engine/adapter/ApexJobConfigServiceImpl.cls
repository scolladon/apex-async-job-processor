public without sharing class ApexJobConfigServiceImpl implements ApexJobConfigService {
  private static final Integer MAX_ENQUEUE_DELAY_IN_MINUTES = 10;
  // apex-mutation-testing disable next-line InlineConstant: unreachable: the lower bound only applies outside business hours, which no test can reach
  private static final Integer MIN_ENQUEUE_DELAY_IN_MINUTES = 0;

  public Boolean isSystemEnabled() {
    return this.getConfig()?.Enabled__c == true;
  }

  public Integer getEnqueueDelayInMinutes() {
    Integer enqueueDelayInMinutes = ApexJobConstant.DEFAULT_IDLE_ENQUEUE_DELAY_IN_MINUTES;

    if (this.nowOutsideBusinessHours()) {
      enqueueDelayInMinutes = Integer.valueOf(this.getConfig()?.EnqueueDelayOutsideBusinessHours__c ?? ApexJobConstant.DEFAULT_IDLE_ENQUEUE_DELAY_IN_MINUTES);
    }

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
    final BusinessHours defaultBusinessHours = [SELECT Id FROM BusinessHours WHERE IsDefault = TRUE AND IsActive = TRUE WITH SYSTEM_MODE];
    // apex-mutation-testing disable next-line FalseReturn: unreachable: the default BusinessHours is open all day and no test can change it
    return !BusinessHours.isWithin(defaultBusinessHours.Id, Datetime.now());
  }
}
