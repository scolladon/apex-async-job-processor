// Probe setup: one warm description, 30 requests, engine enabled.
// Anonymous Apex refuses system mode, so everything runs as user.
final String PROCESSOR = 'OverlapProbeProcessor';
final Integer REQUEST_COUNT = 30;
// replaced by run.sh with a per-run id, so earlier runs in the same org never match
final String RUN_ID = '__RUN_ID__';

JobDescription__c description = new JobDescription__c(
  ProcessorName__c = PROCESSOR,
  Enabled__c = true,
  MaxExecutionsPerMinute__c = 10,
  MaxChunkSize__c = 10,
  MaxChunkSizeLimit__c = 10,
  CpuTimeBaseConsumption__c = 1,
  CpuTimePerItemConsumption__c = 1,
  CpuTimeSafety__c = 0.74,
  RateLog__c = null
);
upsert as user description JobDescription__c.ProcessorName__c;

// requests left by an earlier run would be logged under this description and skew the log sum
delete as user [SELECT Id FROM JobRequest__c WHERE JobDescription__r.ProcessorName__c = :PROCESSOR WITH USER_MODE];

ApexJobConfig__c current = ApexJobConfig__c.getOrgDefaults();
ApexJobConfig__c engineSwitch = current.Id == null ? new ApexJobConfig__c(SetupOwnerId = UserInfo.getOrganizationId()) : new ApexJobConfig__c(Id = current.Id);
engineSwitch.Enabled__c = true;
upsert as user engineSwitch;

for (Integer i = 0; i < REQUEST_COUNT; i++) {
  ApexJobManager.request().forProcessor(PROCESSOR).payload('probe-' + RUN_ID + '-' + i).save();
}
