@IsTest
private class AsyncApexJobExecutorGuardTest {
  @IsTest
  static void givenQueueableContext_whenExecuteWithSystemDisabled_thenNoCandidateSelected() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(false);
    mocks.isRunningSpy.returns(false);
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);

    // Act
    sut.execute(new QueueableContextStub());

    // Assert
    Expect.that(mocks.getJobCandidatesSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenQueueableContext_whenExecuteWhileAnotherExecutorRuns_thenNoCandidateSelected() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(true);
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);

    // Act
    sut.execute(new QueueableContextStub());

    // Assert
    Expect.that(mocks.getJobCandidatesSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenFinalizerContext_whenNotPossibleToReenqueue_thenItLogsTheMessageAndTheStackTrace() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.enqueueIdleContinuationSpy.throwsException(new TestException('Test exception'));
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);

    // Act
    sut.execute((FinalizerContext) null);

    // Assert
    Expect.that(mocks.errorSpy).hasBeenCalledTimes(2);
    Expect.that(mocks.errorSpy).hasBeenCalledWith('Test exception');
  }

  private class TestException extends Exception {
  }

  private class QueueableContextStub implements QueueableContext {
    public Id getJobId() {
      return TestDataFactory.generateUniqueFakeId(JobDescription__c.SObjectType);
    }
  }
}
