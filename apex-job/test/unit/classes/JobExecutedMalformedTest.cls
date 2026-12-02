@IsTest
private class JobExecutedMalformedTest {
  private static final Integer MAX_ATTEMPT = 9999999;

  @IsTest
  static void givenMalformedRequestWithoutAttempt_whenStaged_thenAttemptOne() {
    // Arrange
    final JobRequest__c malformed = ApexJobTestFixture.aJobRequest().withName('bad').build();
    malformed.AttemptNumber__c = null;

    // Act
    stageMalformed(malformed);

    // Assert
    Assert.areEqual(1, malformed.AttemptNumber__c, 'A missing attempt count counts as zero');
  }

  @IsTest
  static void givenMalformedRequestAtSecondAttempt_whenStaged_thenAttemptThree() {
    // Arrange
    final JobRequest__c malformed = ApexJobTestFixture.aJobRequest().withName('bad').withAttemptNumber(2).build();

    // Act
    stageMalformed(malformed);

    // Assert
    Assert.areEqual(3, malformed.AttemptNumber__c, 'The attempt count grows by one');
  }

  @IsTest
  static void givenMalformedRequestAtMaxAttempt_whenStaged_thenAttemptStaysAtMax() {
    // Arrange
    final JobRequest__c malformed = ApexJobTestFixture.aJobRequest().withName('bad').withAttemptNumber(MAX_ATTEMPT).build();

    // Act
    stageMalformed(malformed);

    // Assert
    Assert.areEqual(MAX_ATTEMPT, malformed.AttemptNumber__c, 'The attempt count never exceeds the maximum');
  }

  private static void stageMalformed(final JobRequest__c malformed) {
    final ApexJobTestMock mocks = new ApexJobTestMock();
    final JobDescription__c jobDescription = ApexJobTestFixture.aJobDescription().withName('Malformed').withProcessorName('JobExecutedTest.TestApexJob').withMaxChunkSize(1).build();
    malformed.Id = TestDataFactory.generateUniqueFakeId(JobRequest__c.SObjectType);
    malformed.JobDescription__r = jobDescription;
    final JobExecutable jobExecutable = new JobExecutable(mocks.factoryStub, new List<JobRequest__c>{ malformed });
    final ApexJobResult jobResult = new ApexJobResult(ApexJobStatus.SUCCESS);
    jobResult.consumedLimits = ApexJobTestFixture.aLimitsUsage().withCpuTime(100).build();
    jobResult.malformedRequestErrors = new Map<Id, String>{ malformed.Id => 'Unexpected character at pos 1' };
    final JobExecuted sut = new JobExecuted(mocks.factoryStub, jobExecutable, jobResult);
    sut.stageOutcomeOn(sut.jobDescription);
  }
}
