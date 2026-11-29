@IsTest
private class JobRepositoryImplWriteBackTest {
  private static final String PROCESSOR = 'WriteBackProcessor';
  private static final Integer INITIAL_CHUNK_SIZE = 10;
  private static final Integer RATE_LIMIT = 10;
  private static final Integer EDITED_PRIORITY = 9;
  private static final Integer EDITED_CHUNK_SIZE = 25;
  private static final Integer EDITED_RATE_LIMIT = 5;
  private static final Long FIVE_SECONDS_IN_MS = 5000;

  @IsTest
  static void givenResetInSameSecondAsSelection_whenRecordJobExecution_thenResetModelKept() {
    // Arrange
    final JobDescription__c description = insertDescription();
    final List<JobRequest__c> selected = selectedRequestOf(description);
    ApexJobManager.resetConsumptionModel(PROCESSOR);

    // Act
    Test.startTest();
    recordSuccess(selected);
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

    // Act
    Test.startTest();
    recordSuccess(selected);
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

    // Act
    Test.startTest();
    recordSuccess(selected);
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

    // Act
    Test.startTest();
    recordSuccess(selected);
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

    // Act
    Test.startTest();
    record(selected, failure);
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

    // Act
    Test.startTest();
    recordSuccess(selected);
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

    // Act
    Test.startTest();
    recordSuccess(selected);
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

    // Act
    Test.startTest();
    recordSuccess(selected);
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

    // Act
    Test.startTest();
    recordSuccess(selected);
    Test.stopTest();

    // Assert
    final JobDescription__c persisted = persisted(description.Id);
    Assert.areEqual(1, persisted.SuccessStreak__c, 'Success should be learned');
    Assert.areEqual(INITIAL_CHUNK_SIZE, persisted.MaxChunkSize__c, 'Chunk size should stay at its learned value');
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

  private static void recordSuccess(final List<JobRequest__c> requests) {
    final ApexJobResult result = new ApexJobResult(ApexJobStatus.SUCCESS);
    result.consumedLimits = ApexJobTestFixture.aLimitsUsage().withCpuTime(1).build();
    record(requests, result);
  }

  private static void record(final List<JobRequest__c> requests, final ApexJobResult result) {
    final JobExecuted executed = new JobExecuted(new ApexJobFactoryImpl(), new JobExecutable(new ApexJobFactoryImpl(), requests), result);
    final Id asyncJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    new JobRepositoryImpl().recordJobExecution(new List<JobExecuted>{ executed }, new TestFinalizerContext(asyncJobId));
  }

  private static JobDescription__c persisted(final Id descriptionId) {
    return [
      SELECT Enabled__c, Priority__c, MaxChunkSize__c, SuccessStreak__c, MaxExecutionsPerMinute__c, RateLog__c, ExecutionsInCurrentWindow__c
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
}
