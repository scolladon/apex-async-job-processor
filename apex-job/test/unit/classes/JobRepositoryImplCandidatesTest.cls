@IsTest
private class JobRepositoryImplCandidatesTest {
  @IsTest
  static void givenDefaultRepositoryAndReadyRequest_whenGetJobCandidates_thenSelectsItThroughDefaultFactory() {
    // Arrange
    final JobDescription__c description = ApexJobTestFixture.aJobDescription().withName('TestProcessor').withProcessorName('TestProcessor').enabled().withMaxChunkSize(-1).build();
    insert as system description;
    final JobRequest__c request = ApexJobTestFixture.aJobRequest().withName('TestJob').withJobDescription(description.Id).ready().withAttemptNumber(0).enabled().build();
    insert as system request;
    final JobRepository sut = new JobRepositoryImpl();

    // Act
    final List<JobCandidate> result = sut.getJobCandidates(new List<JobExecuted>());

    // Assert
    Assert.areEqual(1, result.size(), 'The default factory should supply a selector that finds the request');
    Assert.areEqual(request.Id, result[0].jobRequests[0].Id, 'The candidate should hold the ready request');
  }

  @IsTest
  static void givenRequestsOfTwoDescriptions_whenGetJobCandidates_thenOneCandidatePerDescription() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getEligibleJobsSpy.returns(new List<JobRequest__c>{ requestOfFakeDescription('FirstJob'), requestOfFakeDescription('SecondJob') });
    final JobRepository sut = new JobRepositoryImpl(mocks.factoryStub);

    // Act
    final List<JobCandidate> result = sut.getJobCandidates(new List<JobExecuted>());

    // Assert
    Assert.areEqual(2, result.size(), 'Each description should get its own candidate');
  }

  @IsTest
  static void givenTwoRequestsOfOneDescription_whenGetJobCandidates_thenOneCandidateHoldsBoth() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    final Id descriptionId = TestDataFactory.generateUniqueFakeId(JobDescription__c.SObjectType);
    mocks.getEligibleJobsSpy.returns(new List<JobRequest__c>{ requestOf('FirstJob', descriptionId), requestOf('SecondJob', descriptionId) });
    final JobRepository sut = new JobRepositoryImpl(mocks.factoryStub);

    // Act
    final List<JobCandidate> result = sut.getJobCandidates(new List<JobExecuted>());

    // Assert
    Assert.areEqual(1, result.size(), 'Requests of one description should share a candidate');
    Assert.areEqual(2, result[0].jobRequests.size(), 'The candidate should hold both requests');
  }

  private static JobRequest__c requestOfFakeDescription(final String name) {
    return requestOf(name, TestDataFactory.generateUniqueFakeId(JobDescription__c.SObjectType));
  }

  private static JobRequest__c requestOf(final String name, final Id descriptionId) {
    return ApexJobTestFixture.aJobRequest().withName(name).withJobDescription(descriptionId).build();
  }
}
