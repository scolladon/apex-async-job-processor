public class ExecutionWriteBack {
  private static final List<SObjectField> REQUEST_FIELDS = new List<SObjectField>{
    JobRequest__c.Status__c,
    JobRequest__c.LastExecutionMessage__c,
    JobRequest__c.NextExecutionDateTime__c,
    JobRequest__c.AttemptNumber__c,
    JobRequest__c.LastSelectionDateTime__c,
    JobRequest__c.LastExecutionDateTime__c,
    JobRequest__c.WaitTime__c,
    JobRequest__c.ChunkRunTime__c,
    JobRequest__c.UnitRunTime__c,
    JobRequest__c.ProcessingTime__c,
    JobRequest__c.JobIds__c
  };
  private static final List<SObjectField> OUTCOME_FIELDS = new List<SObjectField>{
    JobDescription__c.LastExecutionDateTime__c,
    JobDescription__c.RateLog__c,
    JobDescription__c.RateBlockedUntil__c,
    JobDescription__c.ExecutionsInCurrentWindow__c
  };
  private static final List<SObjectField> LEARNING_COUNTER_FIELDS = new List<SObjectField>{
    JobDescription__c.MaxChunkSize__c,
    JobDescription__c.ConsecutiveFailures__c,
    JobDescription__c.SuccessStreak__c,
    JobDescription__c.SmallestFailingChunk__c,
    JobDescription__c.ConsecutiveVariationCount__c,
    JobDescription__c.KillBackoffUntil__c
  };

  private final JobExecuted executed;
  private final JobDescription__c selected;
  private final JobDescription__c stored;
  private final Boolean changed;

  public static List<String> learningFieldNames() {
    final List<String> names = new List<String>();
    for (ConsumptionModel model : ConsumptionModel.asList()) {
      names.add(model.base);
      names.add(model.perItem);
      names.add(model.safety);
    }
    for (SObjectField field : LEARNING_COUNTER_FIELDS) {
      names.add(String.valueOf(field));
    }
    return names;
  }

  public ExecutionWriteBack(final JobExecuted executed, final JobDescription__c stored) {
    this.executed = executed;
    this.selected = executed.jobDescription;
    this.stored = stored;
    this.changed = stored == null || ExecutionWriteBack.learningFieldsDiffer(this.selected, stored);
  }

  public JobDescription__c outcomeTarget() {
    return this.stored ?? this.selected;
  }

  public Boolean isChanged() {
    return this.changed;
  }

  public List<JobDescription__c> outcomeRows() {
    if (this.stored == null) {
      // apex-mutation-testing disable next-line EmptyReturn: the replacement equals the original empty list
      return new List<JobDescription__c>();
    }
    return new List<JobDescription__c>{ this.outcomeRow() };
  }

  public List<JobDescription__c> learnedRows() {
    if (this.stored == null) {
      // apex-mutation-testing disable next-line EmptyReturn: the replacement equals the original empty list
      return new List<JobDescription__c>();
    }
    final JobDescription__c row = this.outcomeRow();
    for (String name : ExecutionWriteBack.learningFieldNames()) {
      ExecutionWriteBack.copyNamed(this.selected, row, name);
    }
    return new List<JobDescription__c>{ row };
  }

  public List<JobRequest__c> requestRows() {
    final List<JobRequest__c> rows = new List<JobRequest__c>();
    for (JobRequest__c request : this.executed.jobRequests) {
      final JobRequest__c row = new JobRequest__c(Id = request.Id);
      ExecutionWriteBack.copyFields(request, row, REQUEST_FIELDS);
      rows.add(row);
    }
    return rows;
  }

  private JobDescription__c outcomeRow() {
    final JobDescription__c row = new JobDescription__c(Id = this.selected.Id);
    ExecutionWriteBack.copyFields(this.outcomeTarget(), row, OUTCOME_FIELDS);
    return row;
  }

  private static void copyFields(final SObject source, final SObject target, final List<SObjectField> fields) {
    for (SObjectField field : fields) {
      ExecutionWriteBack.copyNamed(source, target, String.valueOf(field));
    }
  }

  private static void copyNamed(final SObject source, final SObject target, final String fieldName) {
    if (source.isSet(fieldName)) {
      target.put(fieldName, source.get(fieldName));
    }
  }

  private static Boolean learningFieldsDiffer(final JobDescription__c selected, final JobDescription__c stored) {
    for (String name : ExecutionWriteBack.learningFieldNames()) {
      if (selected.get(name) != stored.get(name)) {
        return true;
      }
    }
    return false;
  }
}
