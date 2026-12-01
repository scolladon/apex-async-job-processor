public without sharing class JobRepositoryImpl implements JobRepository {
  private static final String JOBIDS_SEP = ';';
  private static final Integer MAX_TRACKED_JOB_IDS = 20;
  private static final Integer ID_15_LENGTH = 15;
  private static final String LEARNING_FAILED_PREFIX = 'AsyncJob: learning skipped for ';

  private ApexJobFactory factory;

  public JobRepositoryImpl() {
    this(new ApexJobFactoryImpl());
  }

  @TestVisible
  private JobRepositoryImpl(final ApexJobFactory factory) {
    this.factory = factory;
  }

  public JobCandidate[] getJobCandidates(final List<JobExecuted> executedJobs) {
    if (Limits.getLimitQueries() - Limits.getQueries() < 2) {
      // At least one query to get eligible jobs
      return new List<JobCandidate>();
    }
    final List<Id> jobDescriptionToExclude = JobRepositoryImpl.extractDescriptionIds(executedJobs);
    final List<JobRequest__c> eligibleJobs = this.factory.getSelector().getEligibleJobs(jobDescriptionToExclude);
    return this.buildCandidates(eligibleJobs);
  }

  private static List<Id> extractDescriptionIds(final List<JobExecuted> executedJobs) {
    if (executedJobs.isEmpty()) {
      // apex-mutation-testing disable next-line EmptyReturn: the replacement equals the original empty list
      return new List<Id>();
    }
    final List<Id> jobDescriptionIds = new List<Id>();
    final Integer executedJobsNumber = executedJobs.size();
    for (Integer i = 0; i < executedJobsNumber; ++i) {
      final JobExecuted executedJob = executedJobs[i];
      final JobDescription__c jobDescription = executedJob.jobDescription;
      jobDescriptionIds.add(jobDescription.Id);
    }
    return jobDescriptionIds;
  }

  private List<JobCandidate> buildCandidates(final List<JobRequest__c> eligibleJobs) {
    final Map<Id, List<JobRequest__c>> jobPerDescription = JobRepositoryImpl.groupJobsByDescription(eligibleJobs);
    final List<JobCandidate> jobCandidates = new List<JobCandidate>();
    final List<Id> jobDescriptionIds = new List<Id>(jobPerDescription.keySet());
    final Integer jobDescriptionIdsNumber = jobDescriptionIds.size();
    for (Integer i = 0; i < jobDescriptionIdsNumber; ++i) {
      final List<JobRequest__c> jobRequests = jobPerDescription.get(jobDescriptionIds[i]);
      final JobCandidate jobCandidate = new JobCandidate(this.factory, jobRequests);
      jobCandidates.add(jobCandidate);
    }
    return jobCandidates;
  }

  private static Map<Id, List<JobRequest__c>> groupJobsByDescription(final List<JobRequest__c> jobs) {
    final Map<Id, List<JobRequest__c>> jobPerDescription = new Map<Id, List<JobRequest__c>>();
    final Integer jobsNumber = jobs.size();
    for (Integer i = 0; i < jobsNumber; ++i) {
      JobRequest__c job = jobs[i];
      if (!jobPerDescription.containsKey(job.JobDescription__c)) {
        jobPerDescription.put(job.JobDescription__c, new List<JobRequest__c>());
      }
      jobPerDescription.get(job.JobDescription__c).add(job);
    }
    return jobPerDescription;
  }

  public void recordJobExecution(final List<JobExecuted> executedJobs, final FinalizerContext ctx) {
    if (executedJobs.isEmpty()) {
      return;
    }
    final String asyncJobId = ctx.getAsyncApexJobId();
    final Map<Id, JobDescription__c> storedById = this.rereadDescriptions(executedJobs);
    final WriteBatch batch = new WriteBatch();
    for (JobExecuted executed : executedJobs) {
      final ExecutionWriteBack writeBack = new ExecutionWriteBack(executed, storedById.get(executed.jobDescription.Id));
      executed.stageOutcomeOn(writeBack.outcomeTarget());
      JobRepositoryImpl.stampJobIds(executed.jobRequests, asyncJobId);
      batch.requestRows.addAll(writeBack.requestRows());
      batch.requestsToDelete.addAll(JobRepositoryImpl.successfulRequestsOf(executed));
      batch.descriptionRows.addAll(this.descriptionRowsOf(executed, writeBack));
    }
    Database.update(batch.rows(), false, AccessLevel.SYSTEM_MODE);
    Database.delete(batch.requestsToDelete, false, AccessLevel.SYSTEM_MODE);
  }

  private Map<Id, JobDescription__c> rereadDescriptions(final List<JobExecuted> executedJobs) {
    final List<String> columns = new List<String>{ 'Id', 'RateLog__c', 'MaxExecutionsPerMinute__c' };
    columns.addAll(ExecutionWriteBack.learningFieldNames());
    final String soql = 'SELECT ' + String.join(columns, ', ') + ' FROM JobDescription__c WHERE Id IN :ids';
    final Map<String, Object> binds = new Map<String, Object>{ 'ids' => JobRepositoryImpl.extractDescriptionIds(executedJobs) };
    return new Map<Id, JobDescription__c>((List<JobDescription__c>) Database.queryWithBinds(soql, binds, AccessLevel.SYSTEM_MODE));
  }

  private List<JobDescription__c> descriptionRowsOf(final JobExecuted executed, final ExecutionWriteBack writeBack) {
    if (writeBack.isChanged()) {
      return writeBack.outcomeRows();
    }
    try {
      executed.stageLearning();
      return writeBack.learnedRows();
    } catch (Exception e) {
      this.factory.getLogger().error(LEARNING_FAILED_PREFIX + executed.describeExecution() + ': ' + e.getTypeName() + ': ' + e.getMessage());
      return writeBack.outcomeRows();
    }
  }

  private static void stampJobIds(final List<JobRequest__c> requests, final String asyncJobId) {
    for (JobRequest__c request : requests) {
      request.JobIds__c = JobRepositoryImpl.buildJobIds(request.JobIds__c, asyncJobId);
    }
  }

  private static List<JobRequest__c> successfulRequestsOf(final JobExecuted executed) {
    final List<JobRequest__c> successful = new List<JobRequest__c>();
    for (JobRequest__c request : executed.jobRequests) {
      if (JobRepositoryImpl.shouldDeleteJobRequest(request)) {
        successful.add(request);
      }
    }
    return successful;
  }

  private static Boolean shouldDeleteJobRequest(final JobRequest__c jobRequest) {
    return jobRequest.Status__c == ApexJobStatus.SUCCESS.name();
  }

  private static String buildJobIds(final String jobIdValues, final String asyncJobId) {
    final List<String> jobIds = String.isNotBlank(jobIdValues) ? jobIdValues.split(JOBIDS_SEP) : new List<String>();
    jobIds.add(asyncJobId.left(ID_15_LENGTH));
    return String.join(keepLast(jobIds, MAX_TRACKED_JOB_IDS), JOBIDS_SEP);
  }

  private static List<String> keepLast(final List<String> values, final Integer count) {
    final List<String> kept = new List<String>();
    for (Integer i = Math.max(0, values.size() - count); i < values.size(); ++i) {
      kept.add(values[i]);
    }
    return kept;
  }

  private class WriteBatch {
    public final List<SObject> descriptionRows = new List<SObject>();
    public final List<SObject> requestRows = new List<SObject>();
    public final List<JobRequest__c> requestsToDelete = new List<JobRequest__c>();

    public List<SObject> rows() {
      final List<SObject> all = new List<SObject>(this.descriptionRows);
      all.addAll(this.requestRows);
      return all;
    }
  }
}
