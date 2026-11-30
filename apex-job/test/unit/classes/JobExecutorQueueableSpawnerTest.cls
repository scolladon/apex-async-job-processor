@IsTest
private class JobExecutorQueueableSpawnerTest {
  private static final Integer NO_DELAY_IN_MINUTES = 0;
  private static final Integer IDLE_DELAY_IN_MINUTES = 3;
  private static final String HELD_SIGNATURE_LOG = 'AsyncJob: an executor with the same signature is already queued, or an aborted one holds it until its delay ends; enqueue skipped';

  @IsTest
  static void givenJobExecutorQueueableSpawner_whenAlreadyQueued_thenJobNotEnqueued() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(true);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    Integer delayInMinutes = 5;

    // Act
    Test.startTest();
    System.enqueueJob(new AsyncApexJobExecutor());
    Id jobId = sut.enqueue(delayInMinutes);
    Test.stopTest();

    // Assert
    Assert.isNull(jobId);
  }

  @IsTest
  static void givenJobExecutorQueueableSpawner_whenQueuedWithSameSignature_thenJobNotEnqueued() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    Integer delayInMinutes = 5;

    // Act
    Test.startTest();
    AsyncOptions options = new AsyncOptions();
    options.MinimumQueueableDelayInMinutes = delayInMinutes;
    options.DuplicateSignature = QueueableDuplicateSignature.Builder().addInteger(delayInMinutes).addString(AsyncApexJobExecutor.class.getName()).build();
    System.enqueueJob(new AsyncApexJobExecutor(), options);
    Id jobId = sut.enqueue(delayInMinutes);
    Test.stopTest();

    // Assert
    Assert.isNull(jobId);
  }

  @IsTest
  static void givenDuplicateSignature_whenEnqueue_thenLogsFailureWithoutFlushing() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    final ApexJobCallOrderLogger logger = new ApexJobCallOrderLogger();
    mocks.getLoggerSpy.returns(logger);
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    Integer delayInMinutes = 5;

    // Act
    Test.startTest();
    AsyncOptions options = new AsyncOptions();
    options.MinimumQueueableDelayInMinutes = delayInMinutes;
    options.DuplicateSignature = QueueableDuplicateSignature.Builder().addInteger(delayInMinutes).addString(AsyncApexJobExecutor.class.getName()).build();
    System.enqueueJob(new AsyncApexJobExecutor(), options);
    sut.enqueue(delayInMinutes);
    Test.stopTest();

    // Assert
    Assert.areEqual(1, logger.countOf(ApexJobCallOrderLogger.ERROR_CALL), 'The enqueue failure must be logged');
    Assert.areEqual(2, logger.countOf(ApexJobCallOrderLogger.DEBUG_CALL), 'The held signature and its stack trace must be logged');
    Assert.areEqual(0, logger.countOf(ApexJobCallOrderLogger.FLUSH_CALL), 'Only the Finalizer flushes the logger');
  }

  @IsTest
  static void givenJobExecutorQueueableSpawner_whenEnqueuedWithDelay_thenJobEnqueued() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    Integer delayInMinutes = 5;

    // Act
    Id jobId = sut.enqueue(delayInMinutes);

    // Assert
    Assert.isNotNull(jobId);
    Expect.that(mocks.flushSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenJobExecutorQueueableSpawner_whenEnqueuedWithMinus1_thenJobNotEnqueued() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    Integer delayInMinutes = -1;

    // Act
    try {
      sut.enqueue(delayInMinutes);
      Assert.fail('Expected exception to be thrown');
    } catch (System.InvalidParameterValueException e) {
      Assert.areEqual('Delay must be greater than or equal to 0 minutes', e.getMessage());
    }
  }

  @IsTest
  static void givenJobExecutorQueueableSpawner_whenEnqueuedWith11_thenJobNotEnqueued() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    Integer delayInMinutes = 11;

    // Act
    try {
      sut.enqueue(delayInMinutes);
      Assert.fail('Expected exception to be thrown');
    } catch (System.InvalidParameterValueException e) {
      Assert.areEqual('Delay must be less than or equal to 10 minutes', e.getMessage());
    }
  }

  @IsTest
  static void givenJobExecutorQueueableSpawner_whenEnqueueWithNullDelay_thenJobEnqueued() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    Integer delayInMinutes = null;

    // Act
    try {
      sut.enqueue(delayInMinutes);
      Assert.fail('Expected exception to be thrown');
    } catch (System.InvalidParameterValueException e) {
      Assert.areEqual('Cannot add null to a deduplication signature', e.getMessage());
    }
  }

  @IsTest
  static void givenJobExecutorQueueableSpawner_whenEnqueueWithoutDelay_thenGetDefaultDelay() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(false);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    sut.enqueue();

    // Assert
    Expect.that(mocks.getEnqueueDelayInMinutesSpy).hasBeenCalled();
  }

  @IsTest
  static void givenWakeUpAlreadyAttempted_whenWakeUpAgain_thenIsRunningQueriedOnce() {
    // Arrange
    ApexJobTransactionContext.reset();
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(true);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    sut.wakeUp();
    sut.wakeUp();

    // Assert
    Expect.that(mocks.isRunningSpy).hasBeenCalledTimes(1);
  }

  @IsTest
  static void givenNoQueueableSlotLeft_whenEnqueue_thenReturnsNullWithoutQuery() {
    // Arrange
    ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    enqueueNoOpJobs(Limits.getLimitQueueableJobs());
    final Id result = sut.enqueue(0);
    Test.stopTest();

    // Assert
    Assert.isNull(result);
    Expect.that(mocks.isRunningSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenLeaseHeldByOtherJob_whenEnqueueContinuation_thenReturnsNull() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isHeldByOtherThanSpy.returns(true);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueueContinuation(parentJobId);
    Test.stopTest();

    // Assert
    Assert.isNull(result, 'a fresh lease of another job blocks the continuation');
    Expect.that(mocks.isHeldByOtherThanSpy).hasBeenCalledWith(parentJobId);
  }

  // Spec: a Finalizer that recorded results runs while its own lease is fresh, so every Queueable that starts in that
  // window yields. An idle executor queued earlier can fire then: it yields and is still Processing when this Finalizer
  // decides. Deferring to it would leave only its idle continuation, stalling the busy chain for the whole idle delay
  // (observed on a scratch org). So the continuation ignores Processing executors and waits only on another job's lease.
  @IsTest
  static void givenYielderProcessingDuringFinalizer_whenEnqueueContinuation_thenEnqueuesWithoutWaitingOnIt() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(true);
    mocks.isProcessingSpy.returns(true);
    mocks.isHeldByOtherThanSpy.returns(false);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueueContinuation(parentJobId);
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'a yielder processing during the Finalizer must not hold back the busy chain');
    Expect.that(mocks.isRunningSpy).hasNotBeenCalled();
    Expect.that(mocks.isProcessingSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenNothingRunning_whenEnqueueContinuation_thenEnqueuesWithoutDelay() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isHeldByOtherThanSpy.returns(false);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueueContinuation(parentJobId);
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'a free continuation must enqueue');
    Expect.that(mocks.getEnqueueDelayInMinutesSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenFreshLease_whenEnqueueIdleContinuation_thenEnqueuesWithIdleDelay() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isHeldByOtherThanSpy.returns(true);
    mocks.isAliveSpy.returns(false);
    mocks.getEnqueueDelayInMinutesSpy.returns(1);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueueIdleContinuation(parentJobId);
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'an idle continuation ignores the lease');
    Expect.that(mocks.isHeldByOtherThanSpy).hasNotBeenCalled();
    Expect.that(mocks.isRunningSpy).hasNotBeenCalled();
    Expect.that(mocks.getEnqueueDelayInMinutesSpy).hasBeenCalledTimes(1);
  }

  @IsTest
  static void givenNothingAliveButParent_whenEnqueueIdleContinuation_thenChecksAliveExcludingParent() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isAliveSpy.returns(false);
    mocks.getEnqueueDelayInMinutesSpy.returns(1);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueueIdleContinuation(parentJobId);
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'nothing else is alive, so the idle continuation is enqueued');
    Expect.that(mocks.isAliveSpy).hasBeenCalledWith(parentJobId);
    Expect.that(mocks.isProcessingSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenOtherExecutorAlive_whenEnqueueIdleContinuation_thenReturnsNull() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isAliveSpy.returns(true);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueueIdleContinuation(parentJobId);
    Test.stopTest();

    // Assert
    Assert.isNull(result, 'another alive executor blocks the idle continuation');
    Expect.that(mocks.isAliveSpy).hasBeenCalledWith(parentJobId);
    Expect.that(mocks.getEnqueueDelayInMinutesSpy).hasNotBeenCalled();
  }

  // Spec: the holder (results) and a yielder (no results) decide at the same time. The holder never waits on the yielder
  // and continues at once; the yielder sees the holder's queued continuation alive and defers to it, merging into the
  // busy chain. The Queueable start check stays the only gate that refuses to run chunks.
  @IsTest
  static void givenHolderAndYielderFinalizers_whenBothDecide_thenHolderContinuesAndYielderDefersToIt() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(true);
    mocks.isHeldByOtherThanSpy.returns(false);
    mocks.isAliveSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(1);
    final Id holderId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final Id yielderId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id holderResult = sut.enqueueContinuation(holderId);
    final Id yielderResult = sut.enqueueIdleContinuation(yielderId);
    Test.stopTest();

    // Assert
    Assert.isNotNull(holderResult, 'the holder continues without waiting on the yielder');
    Assert.isNull(yielderResult, 'the yielder defers to the holder continuation it sees alive');
    Expect.that(mocks.isRunningSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenSignatureWithoutDelayTaken_whenEnqueueContinuation_thenRejectedAsDuplicate() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isHeldByOtherThanSpy.returns(false);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    enqueueExecutorWithSignatureDelay(NO_DELAY_IN_MINUTES);
    final Id result = sut.enqueueContinuation(parentJobId);
    Test.stopTest();

    // Assert
    Assert.isNull(result, 'a continuation carries the no-delay signature');
  }

  @IsTest
  static void givenSystemDisabled_whenEnqueueContinuation_thenReturnsNullWithoutCheckingRunners() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(false);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    final Id result = sut.enqueueContinuation(TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType));

    // Assert
    Assert.isNull(result, 'a disabled engine must not enqueue a continuation');
    Expect.that(mocks.isHeldByOtherThanSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenSystemDisabled_whenEnqueueIdleContinuation_thenReturnsNullWithoutCheckingRunners() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(false);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    final Id result = sut.enqueueIdleContinuation(TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType));

    // Assert
    Assert.isNull(result, 'a disabled engine must not enqueue an idle continuation');
    Expect.that(mocks.isAliveSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenAbortedExecutorHoldsIdleDelaySignature_whenEnqueueIdleContinuation_thenEnqueuesExecutor() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(IDLE_DELAY_IN_MINUTES);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    System.abortJob(enqueueExecutorWithSignatureDelay(IDLE_DELAY_IN_MINUTES));
    final Id result = sut.enqueueIdleContinuation(parentJobId);
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'the idle continuation must enqueue even though an aborted executor still holds the idle signature');
  }

  @IsTest
  static void givenIdleContinuationEnqueued_whenSameDelaySignatureUsed_thenNotRejected() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(IDLE_DELAY_IN_MINUTES);
    final Id parentJobId = TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id idleJobId = sut.enqueueIdleContinuation(parentJobId);
    final Id signedJobId = enqueueExecutorWithSignatureDelay(IDLE_DELAY_IN_MINUTES);
    Test.stopTest();

    // Assert
    Assert.isNotNull(idleJobId, 'the idle continuation is enqueued');
    Assert.isNotNull(signedJobId, 'the idle continuation carries no signature, so the same signature stays free');
  }

  @IsTest
  static void givenAbortedExecutorHoldsIdleDelaySignature_whenEnqueue_thenEnqueuesExecutor() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(IDLE_DELAY_IN_MINUTES);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    System.abortJob(enqueueExecutorWithSignatureDelay(IDLE_DELAY_IN_MINUTES));
    final Id result = sut.enqueue();
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'the Watcher must enqueue even though an aborted executor still holds the idle signature');
  }

  @IsTest
  static void givenWatcherEnqueued_whenSameDelaySignatureUsed_thenNotRejected() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(IDLE_DELAY_IN_MINUTES);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id watcherJobId = sut.enqueue();
    final Id signedJobId = enqueueExecutorWithSignatureDelay(IDLE_DELAY_IN_MINUTES);
    Test.stopTest();

    // Assert
    Assert.isNotNull(watcherJobId, 'the Watcher enqueues');
    Assert.isNotNull(signedJobId, 'the Watcher executor carries no signature, so the same signature is free');
  }

  @IsTest
  static void givenExecutorAlive_whenEnqueue_thenReturnsNullWithoutEnqueuing() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(IDLE_DELAY_IN_MINUTES);
    mocks.isAliveSpy.returns(true);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueue();
    final Integer enqueuedJobs = Limits.getQueueableJobs();
    Test.stopTest();

    // Assert
    Assert.isNull(result, 'an alive executor must keep the Watcher from enqueuing');
    Assert.areEqual(0, enqueuedJobs, 'the Watcher must not even attempt an enqueue');
    Expect.that(mocks.debugSpy).hasNotBeenCalled();
    Expect.that(mocks.errorSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenFreshLease_whenEnqueue_thenReturnsNullWithoutAliveCheck() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(IDLE_DELAY_IN_MINUTES);
    mocks.isHeldByOtherThanSpy.returns(true);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueue();
    Test.stopTest();

    // Assert
    Assert.isNull(result, 'a fresh lease must keep the Watcher from enqueuing');
    Expect.that(mocks.isAliveSpy).hasNotBeenCalled();
    Expect.that(mocks.debugSpy).hasNotBeenCalled();
    Expect.that(mocks.errorSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenNothingAlive_whenEnqueue_thenChecksAliveExcludingNoExecutor() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(IDLE_DELAY_IN_MINUTES);
    mocks.isHeldByOtherThanSpy.returns(false);
    mocks.isAliveSpy.returns(false);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    final Id noExcludedExecutor = null;

    // Act
    Test.startTest();
    final Id result = sut.enqueue();
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'with nothing alive the Watcher enqueues');
    Expect.that(mocks.isAliveSpy).hasBeenCalledWith(noExcludedExecutor);
    Expect.that(mocks.isRunningSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenDuplicateSignature_whenEnqueue_thenLogsHeldSignatureInsteadOfEngineKilled() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);
    final Integer delayInMinutes = 5;

    // Act
    Test.startTest();
    enqueueExecutorWithSignatureDelay(delayInMinutes);
    sut.enqueue(delayInMinutes);
    Test.stopTest();

    // Assert
    Expect.that(mocks.debugSpy).hasBeenCalledWith(HELD_SIGNATURE_LOG);
  }

  private static Id enqueueExecutorWithSignatureDelay(final Integer delayInMinutes) {
    final AsyncOptions options = new AsyncOptions();
    options.MinimumQueueableDelayInMinutes = delayInMinutes;
    options.DuplicateSignature = QueueableDuplicateSignature.Builder().addInteger(delayInMinutes).addString(AsyncApexJobExecutor.class.getName()).build();
    return System.enqueueJob(new AsyncApexJobExecutor(), options);
  }

  private static void enqueueNoOpJobs(final Integer remaining) {
    if (remaining <= 0) {
      return;
    }
    System.enqueueJob(new NoOpQueueable());
    enqueueNoOpJobs(remaining - 1);
  }

  private class NoOpQueueable implements Queueable {
    public void execute(final QueueableContext context) {
      Assert.isNotNull(context, 'A queueable runs with a context');
    }
  }
}
