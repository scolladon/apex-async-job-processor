trigger OverlapProbeSlowFinalizer on JobDescription__c(before update) {
  OverlapProbeProcessor.burnOnExecutionStamp(Trigger.new, Trigger.oldMap);
}
