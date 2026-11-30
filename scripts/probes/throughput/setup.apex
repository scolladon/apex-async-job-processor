// Throughput probe setup: one fresh description at its cold defaults, ITEMS requests of BURN_MS each.
// Anonymous Apex refuses system mode, so the probe's own DML runs as user.
final String PROCESSOR = 'ThroughputProbeProcessor';
final Integer BURN_MS = __BURN_MS__;
final Integer ITEMS = __ITEMS__;

// nothing learned by the previous point survives: the row is recreated, not reset
delete as user [SELECT Id FROM JobDescription__c WHERE ProcessorName__c = :PROCESSOR WITH USER_MODE];
// the subscriber's path: every field the builder leaves unset takes its object default
final JobDescription__c description = ApexJobManager.define().processor(PROCESSOR).maxExecutionsPerMinute(__RATE__).save();
final JobDescription__c cold = [SELECT MaxChunkSize__c, SuccessStreak__c, CpuTimeSafety__c FROM JobDescription__c WHERE Id = :description.Id WITH USER_MODE];
System.debug(LoggingLevel.ERROR, 'THROUGHPUT_PROBE COLD ' + cold.MaxChunkSize__c + ' ' + cold.SuccessStreak__c + ' ' + cold.CpuTimeSafety__c);

// one bulk insert: ApexJobManager.request() saves one row per DML statement, which would cap ITEMS at the 150 statement limit
final List<JobRequest__c> requests = new List<JobRequest__c>();
for (Integer i = 0; i < ITEMS; i++) {
  requests.add(new JobRequest__c(JobDescription__c = description.Id, Status__c = 'READY', Enabled__c = true, Argument__c = JSON.serialize(BURN_MS)));
}
insert as user requests;
// printed last: the run time includes the enqueue latency of the first hop, like every later hop
System.debug(LoggingLevel.ERROR, 'THROUGHPUT_PROBE T0 ' + System.now().getTime());
