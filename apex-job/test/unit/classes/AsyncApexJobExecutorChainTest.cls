@IsTest
private class AsyncApexJobExecutorChainTest {
  private static final Id QUEUEABLE_JOB_ID = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
  private static final Id PARENT_JOB_ID = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);

  @IsTest
  static void givenChunkExecuted_whenQueueableEnds_thenHoldsLeaseForOwnJob() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    arrangeOneChunk(mocks);
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);

    // Act
    sut.execute(new FixedQueueableContext());

    // Assert
    Expect.that(mocks.holdForSpy).hasBeenCalledTimes(1);
    Expect.that(mocks.holdForSpy).hasBeenCalledWith(QUEUEABLE_JOB_ID);
  }

  @IsTest
  static void givenNoChunkExecuted_whenQueueableEnds_thenHoldsNoLease() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getJobCandidatesSpy.returns(new List<JobCandidate>());
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);

    // Act
    sut.execute(new FixedQueueableContext());

    // Assert
    Expect.that(mocks.holdForSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenResults_whenFinalizerRuns_thenEnqueuesContinuationOfParent() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);
    seedResult(sut);

    // Act
    sut.execute(new SucceededParentContext());

    // Assert
    Expect.that(mocks.enqueueContinuationSpy).hasBeenCalledTimes(1);
    Expect.that(mocks.enqueueContinuationSpy).hasBeenCalledWith(PARENT_JOB_ID);
    Expect.that(mocks.enqueueIdleContinuationSpy).hasNotBeenCalled();
    Expect.that(mocks.releaseForSpy).hasBeenCalledWith(PARENT_JOB_ID);
  }

  @IsTest
  static void givenNoResults_whenFinalizerRuns_thenEnqueuesIdleContinuationOfParent() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);

    // Act
    sut.execute(new SucceededParentContext());

    // Assert
    Expect.that(mocks.enqueueIdleContinuationSpy).hasBeenCalledTimes(1);
    Expect.that(mocks.enqueueIdleContinuationSpy).hasBeenCalledWith(PARENT_JOB_ID);
    Expect.that(mocks.enqueueContinuationSpy).hasNotBeenCalled();
    Expect.that(mocks.releaseForSpy).hasBeenCalledWith(PARENT_JOB_ID);
  }

  @IsTest
  static void givenRecordingThrows_whenFinalizerRuns_thenReleasesLeaseThenEnqueuesIdleContinuation() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.recordJobExecutionSpy.throwsException(new TestException('Test exception'));
    final OrderRecorder recorder = new OrderRecorder();
    mocks.getExecutorLeaseSpy.returns(recorder);
    mocks.spawnerSpy.returns(recorder);
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);
    seedResult(sut);

    // Act
    sut.execute(new SucceededParentContext());

    // Assert
    Assert.areEqual(new List<String>{ 'releaseFor', 'enqueueIdleContinuation' }, recorder.calls, 'The lease is released before the idle continuation is enqueued');
  }

  @IsTest
  static void givenNullFinalizerContext_whenFinalizerRuns_thenContinuationExcludesNothing() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    final AsyncApexJobExecutor sut = new AsyncApexJobExecutor(mocks.factoryStub);

    // Act
    sut.execute((FinalizerContext) null);

    // Assert
    Assert.isNull(mocks.enqueueIdleContinuationSpy.getArguments(0).get(0), 'No parent job is excluded');
    Assert.isNull(mocks.releaseForSpy.getArguments(0).get(0), 'No parent lease is released');
  }

  private static void arrangeOneChunk(final ApexJobTestMock mocks) {
    final Mock jobExecutedMock = Mock.forType(JobExecuted.class);
    final Mock jobExecutableMock = Mock.forType(JobExecutable.class);
    jobExecutableMock.spyOn('executeChunk').returns(jobExecutedMock.stub);
    final Mock jobCandidateMock = Mock.forType(JobCandidate.class);
    jobCandidateMock.spyOn('getExecutableChunk').returns((JobExecutable) jobExecutableMock.stub);
    mocks.getJobCandidatesSpy.returnsOnce(new List<JobCandidate>{ (JobCandidate) jobCandidateMock.stub });
    mocks.getJobCandidatesSpy.returns(new List<JobCandidate>());
  }

  private static void seedResult(final AsyncApexJobExecutor sut) {
    sut.jobExecutionResults.add((JobExecuted) Mock.forType(JobExecuted.class).stub);
  }

  private class FixedQueueableContext implements QueueableContext {
    public Id getJobId() {
      return QUEUEABLE_JOB_ID;
    }
  }

  private class SucceededParentContext implements FinalizerContext {
    public Id getAsyncApexJobId() {
      return PARENT_JOB_ID;
    }
    public ParentJobResult getResult() {
      return ParentJobResult.SUCCESS;
    }
    public Exception getException() {
      return null;
    }
    public Id getRequestId() {
      return null;
    }
  }

  private class OrderRecorder implements ExecutorLease, JobExecutorSpawner {
    public List<String> calls = new List<String>();

    public Boolean isHeldByOtherThan(final Id executorJobId) {
      this.calls.add('isHeldByOtherThan');
      return false;
    }
    public void holdFor(final Id queueableJobId) {
      this.calls.add('holdFor');
    }
    public void releaseFor(final Id parentJobId) {
      this.calls.add('releaseFor');
    }
    public Id enqueue(final Integer delayInMinutes) {
      this.calls.add('enqueue');
      return null;
    }
    public Id enqueue() {
      this.calls.add('enqueue');
      return null;
    }
    public void wakeUp() {
      this.calls.add('wakeUp');
    }
    public Id enqueueContinuation(final Id parentJobId) {
      this.calls.add('enqueueContinuation');
      return null;
    }
    public Id enqueueIdleContinuation(final Id parentJobId) {
      this.calls.add('enqueueIdleContinuation');
      return null;
    }
  }

  private class TestException extends Exception {
  }
}
