// Launch Functional Test Script
// This script enqueues the AsyncApexJobExecutor to start processing functional test jobs
final Id orgDefaultsId = ApexJobConfig__c.getOrgDefaults().Id;
final ApexJobConfig__c orgConfig = orgDefaultsId == null ? new ApexJobConfig__c(SetupOwnerId = UserInfo.getOrganizationId()) : new ApexJobConfig__c(Id = orgDefaultsId);
orgConfig.Enabled__c = true;
orgConfig.EnqueueDelayOutsideBusinessHours__c = 1;
upsert as user orgConfig;
Id jobId = System.enqueueJob(new AsyncApexJobExecutor());