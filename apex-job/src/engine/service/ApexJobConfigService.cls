public interface ApexJobConfigService {
  Boolean isSystemEnabled();
  Integer getEnqueueDelayInMinutes();
  String getLoggerClassName();
  ApexJobConfig__c getConfig();
}
