@IsTest
private class JobRepositoryImplWriteBackTest {
  private static final String PROCESSOR = 'WriteBackProcessor';
  private static final Integer INITIAL_CHUNK_SIZE = 10;
  private static final Integer RATE_LIMIT = 10;
  private static final Integer EDITED_PRIORITY = 9;
  private static final Integer EDITED_CHUNK_SIZE = 25;
  private static final Integer EDITED_RATE_LIMIT = 5;
  private static final String FAULTY_PROCESSOR = 'FaultyProcessor';
  private static final String HEALTHY_PROCESSOR = 'HealthyProcessor';
  private static final Long FIVE_SECONDS_IN_MS = 5000;
  private static final Integer CORRUPTED_SUCCESS_STREAK = 99;
  private static final Integer CORRUPTED_CHUNK_SIZE = 1;

  @IsTest
  static void givenResetInSameSecondAsSelection_whenRecordJobExecution_thenResetModelKept() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    ApexJobManager.resetConsumptionModel(PROCESSOR);
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    recordSuccess(sut, selected);
    Test.stopTest();

    // Assert
    final JobDescription__c persisted = persisted(description.Id);
    Assert.areEqual(ApexJobConstant.UNKNOWN_MAX_CHUNK_SIZE, persisted.MaxChunkSize__c, 'Reset model should not be overwritten by the learned one');
    Assert.areEqual(0, persisted.SuccessStreak__c, 'Learning should be skipped after a reset');
  }

  @IsTest
  static void givenPriorityEditedDuringRun_whenRecordJobExecution_thenLearnsAndKeepsPriority() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    update as system new JobDescription__c(Id = description.Id, Priority__c = EDITED_PRIORITY);
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    recordSuccess(sut, selected);
    Test.stopTest();

    // Assert
    final JobDescription__c persisted = persisted(description.Id);
    Assert.areEqual(EDITED_PRIORITY, persisted.Priority__c, 'Priority edited during the run should survive');
    Assert.areEqual(1, persisted.SuccessStreak__c, 'A non-learned edit should not skip learning');
  }

  @IsTest
  static void givenMaxChunkSizeEditedDuringRun_whenRecordJobExecution_thenLearningSkipped() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    update as system new JobDescription__c(Id = description.Id, MaxChunkSize__c = EDITED_CHUNK_SIZE);
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    recordSuccess(sut, selected);
    Test.stopTest();

    // Assert
    final JobDescription__c persisted = persisted(description.Id);
    Assert.areEqual(EDITED_CHUNK_SIZE, persisted.MaxChunkSize__c, 'Manual chunk size should be kept');
    Assert.areEqual(0, persisted.SuccessStreak__c, 'Learning should be skipped after a manual learned-field edit');
  }

  @IsTest
  static void givenDescriptionDisabledDuringRun_whenRecordJobExecution_thenStaysDisabled() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    ApexJobManager.disableJobDescription(description.Id);
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    recordSuccess(sut, selected);
    Test.stopTest();

    // Assert
    Assert.isFalse(persisted(description.Id).Enabled__c, 'Description disabled during the run should stay disabled');
  }

  @IsTest
  static void givenRequestDisabledDuringRun_whenRecordJobExecution_thenStaysDisabled() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    ApexJobManager.disableJobRequest(selected[0].Id);
    final ApexJobResult failure = new ApexJobResult(ApexJobStatus.FAILURE, new ApexJobResult.ApexJobError('boom', ''));
    failure.consumedLimits = ApexJobTestFixture.aLimitsUsage().withCpuTime(1).build();
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    record(sut, selected, failure);
    Test.stopTest();

    // Assert
    final JobRequest__c persisted = [SELECT Enabled__c, Status__c FROM JobRequest__c WHERE Id = :selected[0].Id WITH SYSTEM_MODE];
    Assert.isFalse(persisted.Enabled__c, 'Request disabled during the run should stay disabled');
    Assert.areEqual(ApexJobStatus.FAILURE.name(), persisted.Status__c, 'Request status should still be recorded');
  }

  @IsTest
  static void givenRateLimitChangedDuringRun_whenRecordJobExecution_thenNewLimitKept() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    update as system new JobDescription__c(Id = description.Id, MaxExecutionsPerMinute__c = EDITED_RATE_LIMIT, Priority__c = EDITED_PRIORITY);
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    recordSuccess(sut, selected);
    Test.stopTest();

    // Assert
    final JobDescription__c persisted = persisted(description.Id);
    Assert.areEqual(EDITED_RATE_LIMIT, persisted.MaxExecutionsPerMinute__c, 'New rate limit should be kept');
    Assert.areEqual(EDITED_PRIORITY, persisted.Priority__c, 'New priority should be kept');
  }

  @IsTest
  static void givenRateLogWrittenDuringRun_whenRecordJobExecution_thenKeepsBothEntries() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    final Long otherEnd = System.now().getTime() - FIVE_SECONDS_IN_MS;
    update as system new JobDescription__c(Id = description.Id, RateLog__c = otherEnd + ':3;');
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    recordSuccess(sut, selected);
    Test.stopTest();

    // Assert
    final JobDescription__c persisted = persisted(description.Id);
    Assert.isTrue(persisted.RateLog__c.startsWith(otherEnd + ':3;'), 'Entry written during the run should be kept');
    Assert.areEqual(4, persisted.ExecutionsInCurrentWindow__c, 'Window should count the other entry and this chunk');
  }

  @IsTest
  static void givenResetDuringRun_whenRecordJobExecution_thenChunkStillCountsAgainstRateLimit() {
    // Arrange
    final Long loggedEnd = System.now().getTime() - FIVE_SECONDS_IN_MS;
    final JobDescription__c description = insertDescription(descriptionBuilder().withRateLog(loggedEnd + ':2;').build());
    final List<JobRequest__c> selected = selectedRequestOf(description);
    ApexJobManager.resetConsumptionModel(PROCESSOR);
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    recordSuccess(sut, selected);
    Test.stopTest();

    // Assert
    final JobDescription__c persisted = persisted(description.Id);
    Assert.areEqual(1, persisted.ExecutionsInCurrentWindow__c, 'Only this chunk should be counted after the reset cleared the log');
    Assert.isFalse(persisted.RateLog__c.contains(loggedEnd + ':2;'), 'Entry cleared by the reset should not come back');
  }

  @IsTest
  static void givenUnchangedDescription_whenRecordJobExecution_thenLearnsFromChunk() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    Test.startTest();
    recordSuccess(sut, selected);
    Test.stopTest();

    // Assert
    final JobDescription__c persisted = persisted(description.Id);
    Assert.areEqual(1, persisted.SuccessStreak__c, 'Success should be learned');
    Assert.areEqual(INITIAL_CHUNK_SIZE, persisted.MaxChunkSize__c, 'Chunk size should stay at its learned value');
  }

  @IsTest
  static void givenLearnerThrowsForOneDescription_whenRecordJobExecution_thenOtherChunkLearnsAndFaultyChunkKeepsOutcome() {
    // Arrange
    final JobDescription__c faulty = insertDescription(descriptionBuilder().withName(FAULTY_PROCESSOR).withProcessorName(FAULTY_PROCESSOR).build());
    final JobDescription__c healthy = insertDescription(descriptionBuilder().withName(HEALTHY_PROCESSOR).withProcessorName(HEALTHY_PROCESSOR).build());
    final List<JobRequest__c> faultyRequests = selectedRequestOf(faulty);
    final List<JobRequest__c> healthyRequests = requestsOf(selectedRequestOf(healthy), healthy);
    final RecordingLogger logger = new RecordingLogger();
    new ApexJobFactoryImpl().adoptLogger(logger);
    final ApexJobFactoryImpl factory = new ThrowingLearnerFactory(faulty.Id);
    final JobRepository sut = new JobRepositoryImpl(factory);

    // Act
    Test.startTest();
    recordAll(sut, factory, new List<List<JobRequest__c>>{ faultyRequests, healthyRequests });
    Test.stopTest();

    // Assert
    final JobDescription__c persistedFaulty = persisted(faulty.Id);
    Assert.areEqual(0, [SELECT COUNT() FROM JobRequest__c WHERE JobDescription__c = :faulty.Id WITH SYSTEM_MODE], 'Faulty chunk outcome should still delete its request');
    Assert.isTrue(persistedFaulty.RateLog__c.endsWith(':1;'), 'Faulty chunk should still count against the rate limit');
    Assert.isNotNull(persistedFaulty.LastExecutionDateTime__c, 'Faulty chunk should still stamp its last execution');
    Assert.areEqual(0, persistedFaulty.SuccessStreak__c, 'Learning should be skipped for the faulty chunk');
    Assert.areEqual(INITIAL_CHUNK_SIZE, persistedFaulty.MaxChunkSize__c, 'Chunk size should not be learned for the faulty chunk');
    Assert.areEqual(0, [SELECT COUNT() FROM JobRequest__c WHERE JobDescription__c = :healthy.Id WITH SYSTEM_MODE], 'Other chunk should delete its request');
    Assert.areEqual(1, persisted(healthy.Id).SuccessStreak__c, 'Other chunk should still be learned');
    Assert.areEqual(1, logger.errors.size(), 'Exactly one learning failure should be logged');
    Assert.isTrue(logger.errors[0].contains(FAULTY_PROCESSOR) && logger.errors[0].contains('TestException'), 'Log should name the description and the exception');
    Assert.isTrue(logger.errors[0].contains(': ' + new TestException().getTypeName() + ': '), 'Log should separate the description, the type and the message');
  }

  private static ApexJobTestFixture.JobDescriptionBuilder descriptionBuilder() {
    return ApexJobTestFixture.aJobDescription()
      .withName(PROCESSOR)
      .withProcessorName(PROCESSOR)
      .enabled()
      .withMaxChunkSize(INITIAL_CHUNK_SIZE)
      .withMaxExecutionsPerMinute(RATE_LIMIT)
      .withMaxExecutionAttempt(5);
  }

  private static JobDescription__c insertDescription() {
    return insertDescription(descriptionBuilder().build());
  }

  private static JobDescription__c insertDescription(final JobDescription__c description) {
    insert as system description;
    return description;
  }

  private static List<JobRequest__c> selectedRequestOf(final JobDescription__c description) {
    insert as system ApexJobTestFixture.aJobRequest().withJobDescription(description.Id).ready().withAttemptNumber(0).enabled().build();
    return new JobSelectorImpl().getEligibleJobs(new List<Id>());
  }

  private static void recordSuccess(final JobRepository sut, final List<JobRequest__c> requests) {
    final ApexJobResult result = new ApexJobResult(ApexJobStatus.SUCCESS);
    result.consumedLimits = ApexJobTestFixture.aLimitsUsage().withCpuTime(1).build();
    record(sut, requests, result);
  }

  private static void record(final JobRepository sut, final List<JobRequest__c> requests, final ApexJobResult result) {
    final JobExecuted executed = new JobExecuted(new ApexJobFactoryImpl(), new JobExecutable(new ApexJobFactoryImpl(), requests), result);
    final Id asyncJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    sut.recordJobExecution(new List<JobExecuted>{ executed }, new TestFinalizerContext(asyncJobId));
  }

  private static List<JobRequest__c> requestsOf(final List<JobRequest__c> selected, final JobDescription__c description) {
    final List<JobRequest__c> own = new List<JobRequest__c>();
    for (JobRequest__c request : selected) {
      if (request.JobDescription__c == description.Id) {
        own.add(request);
      }
    }
    return own;
  }

  private static void recordAll(final JobRepository sut, final ApexJobFactoryImpl factory, final List<List<JobRequest__c>> requestsPerChunk) {
    final List<JobExecuted> executedChunks = new List<JobExecuted>();
    for (List<JobRequest__c> requests : requestsPerChunk) {
      final ApexJobResult result = new ApexJobResult(ApexJobStatus.SUCCESS);
      result.consumedLimits = ApexJobTestFixture.aLimitsUsage().withCpuTime(1).build();
      executedChunks.add(new JobExecuted(factory, new JobExecutable(factory, requests), result));
    }
    final Id asyncJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    sut.recordJobExecution(executedChunks, new TestFinalizerContext(asyncJobId));
  }

  private static JobDescription__c persisted(final Id descriptionId) {
    return [
      SELECT Enabled__c, Priority__c, MaxChunkSize__c, SuccessStreak__c, MaxExecutionsPerMinute__c, RateLog__c, ExecutionsInCurrentWindow__c, LastExecutionDateTime__c
      FROM JobDescription__c
      WHERE Id = :descriptionId
      WITH SYSTEM_MODE
    ];
  }

  private class TestFinalizerContext implements FinalizerContext {
    private Id asyncJobId;
    public TestFinalizerContext(Id asyncJobId) {
      this.asyncJobId = asyncJobId;
    }
    public Id getAsyncApexJobId() {
      return this.asyncJobId;
    }
    public Id getRequestId() {
      return null;
    }
    public System.ParentJobResult getResult() {
      return ParentJobResult.SUCCESS;
    }
    public Exception getException() {
      return null;
    }
  }

  private class TestException extends Exception {
  }

  // corrupts learned fields before throwing, as a learner failing midway does
  private class ThrowingLearner implements ConsumptionLearner {
    private final JobDescription__c job;
    public ThrowingLearner(final JobDescription__c job) {
      this.job = job;
    }
    public void adjustFromSuccess(final LimitsUsage consumedLimits, final Integer chunkSize) {
      this.failMidway();
    }
    public void adjustFromFailure(final LimitsUsage consumedLimits, final Integer chunkSize) {
      this.failMidway();
    }
    public void adjustFromKill(final Integer chunkSize, final Datetime killedAt) {
      this.failMidway();
    }
    private void failMidway() {
      this.job.SuccessStreak__c = CORRUPTED_SUCCESS_STREAK;
      this.job.MaxChunkSize__c = CORRUPTED_CHUNK_SIZE;
      throw new TestException('learning failed');
    }
  }

  private class ThrowingLearnerFactory extends ApexJobFactoryImpl {
    private Id faultyDescriptionId;
    public ThrowingLearnerFactory(Id faultyDescriptionId) {
      this.faultyDescriptionId = faultyDescriptionId;
    }
    public override ConsumptionLearner getConsumptionLearner(final JobDescription__c jobDescription) {
      if (jobDescription.Id == this.faultyDescriptionId) {
        return new ThrowingLearner(jobDescription);
      }
      return super.getConsumptionLearner(jobDescription);
    }
  }

  private class RecordingLogger implements ApexJobLogger {
    public List<String> errors = new List<String>();
    public List<String> debugs = new List<String>();
    public Integer flushCount = 0;
    public void error(String message) {
      this.errors.add(message);
    }
    public void debug(String message) {
      this.debugs.add(message);
    }
    public void flush() {
      this.flushCount++;
    }
  }
}
