// Probe setup: one warm description, 30 requests, engine enabled.
// Anonymous Apex refuses system mode, so everything runs as user.
final String PROCESSOR = 'OverlapProbeProcessor';
final Integer REQUEST_COUNT = 30;

JobDescription__c description = new JobDescription__c(
  ProcessorName__c = PROCESSOR,
  Enabled__c = true,
  MaxExecutionsPerMinute__c = 10,
  MaxChunkSize__c = 10,
  MaxChunkSizeLimit__c = 10,
  CpuTimeBaseConsumption__c = 1,
  CpuTimePerItemConsumption__c = 1,
  CpuTimeSafety__c = 0.74
);
upsert as user description JobDescription__c.ProcessorName__c;

ApexJobConfig__c orgConfig = ApexJobConfig__c.getOrgDefaults();
orgConfig.Enabled__c = true;
upsert as user orgConfig;

for (Integer i = 0; i < REQUEST_COUNT; i++) {
  ApexJobManager.request().forProcessor(PROCESSOR).payload('probe-' + i).save();
}
