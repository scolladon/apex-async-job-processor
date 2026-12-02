@IsTest
private class JobSelectorImplLimitsTest {
  private static final String REQUEST_NAME = 'CalloutRequest';
  private static final Integer SINGLE_CALLOUT = 1;

  @IsTest
  static void givenCalloutsPartlySpentAndNoDmlYet_whenGetEligibleJobs_thenSelectsJobWithinRemainingCallouts() {
    // Arrange
    insertDueRequest(describeJob(SINGLE_CALLOUT, ApexJobConstant.UNKNOWN_MAX_CHUNK_SIZE));
    final JobSelectorImpl sut = selectorWithCallouts(Limits.getLimitCallouts() - SINGLE_CALLOUT);

    // Act
    Test.startTest();
    final List<JobRequest__c> result = sut.getEligibleJobs(null);
    Test.stopTest();

    // Assert
    Assert.areEqual(1, result.size(), 'Should select the job whose callout needs fit the remaining callouts when nothing is pending');
  }

  @IsTest
  static void givenAllCalloutsAvailableAndDmlDone_whenGetEligibleJobs_thenSelectsJobWithCallouts() {
    // Arrange
    final JobRequest__c request = insertDueRequest(describeJob(SINGLE_CALLOUT, ApexJobConstant.UNKNOWN_MAX_CHUNK_SIZE));
    final JobSelectorImpl sut = selectorWithCallouts(Limits.getLimitCallouts());

    // Act
    Test.startTest();
    update as system request;
    final List<JobRequest__c> result = sut.getEligibleJobs(null);
    Test.stopTest();

    // Assert
    Assert.areEqual(1, result.size(), 'Should select the job with callouts when no callout was spent, whatever the pending DML');
  }

  @IsTest
  static void givenJobNeedingMoreCalloutsThanAvailable_whenGetEligibleJobs_thenExcludesIt() {
    // Arrange
    insertDueRequest(describeJob(Limits.getLimitCallouts() + SINGLE_CALLOUT, ApexJobConstant.UNKNOWN_MAX_CHUNK_SIZE));
    final JobSelectorImpl sut = selectorWithCallouts(Limits.getLimitCallouts());

    // Act
    Test.startTest();
    final List<JobRequest__c> result = sut.getEligibleJobs(null);
    Test.stopTest();

    // Assert
    Assert.isTrue(result.isEmpty(), 'Should exclude the job whose callout needs exceed the available callouts');
  }

  @IsTest
  static void givenExecutedJobsAndChunkSizeZero_whenGetEligibleJobs_thenSelectsTheJob() {
    // Arrange
    ApexJobTransactionContext.getInstance().markExecutedJobs();
    insertDueRequest(describeJob(0, 0));
    final JobSelectorImpl sut = selectorWithCallouts(Limits.getLimitCallouts());

    // Act
    Test.startTest();
    final List<JobRequest__c> result = sut.getEligibleJobs(null);
    Test.stopTest();

    // Assert
    Assert.areEqual(1, result.size(), 'Should select a job whose chunk size is known, even when it is zero');
  }

  @IsTest
  static void givenNoExecutedJobsAndChunkSizeBelowUnknown_whenGetEligibleJobs_thenExcludesIt() {
    // Arrange
    final Integer belowUnknownChunkSize = ApexJobConstant.UNKNOWN_MAX_CHUNK_SIZE - 1;
    insertDueRequest(describeJob(0, belowUnknownChunkSize));
    final JobSelectorImpl sut = selectorWithCallouts(Limits.getLimitCallouts());

    // Act
    Test.startTest();
    final List<JobRequest__c> result = sut.getEligibleJobs(null);
    Test.stopTest();

    // Assert
    Assert.areEqual(0, result.size(), 'Should not select a job whose chunk size is below the unknown marker');
  }

  private static JobSelectorImpl selectorWithCallouts(final Integer availableCallouts) {
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getAvailableLimitsSpy.returns(ApexJobTestFixture.aLimitsUsage().withCallout(availableCallouts).build());
    return new JobSelectorImpl(mocks.factoryStub);
  }

  private static JobDescription__c describeJob(final Integer calloutConsumption, final Integer maxChunkSize) {
    return ApexJobTestFixture.aJobDescription().enabled().withMaxChunkSize(maxChunkSize).withConsumption(JobDescription__c.CalloutBaseConsumption__c, calloutConsumption).buildAndInsert();
  }

  private static JobRequest__c insertDueRequest(final JobDescription__c description) {
    return ApexJobTestFixture.aJobRequest()
      .withJobDescription(description)
      .enabled()
      .withStatus(ApexJobStatus.READY)
      .withNextExecutionDateTime(System.now().addMinutes(-5))
      .withAttemptNumber(0)
      .withName(REQUEST_NAME)
      .withArgument('{"callout": "test"}')
      .buildAndInsert();
  }
}
