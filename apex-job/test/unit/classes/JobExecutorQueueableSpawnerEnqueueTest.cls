@IsTest
private class JobExecutorQueueableSpawnerEnqueueTest {
  private static final Integer NO_DELAY_IN_MINUTES = 0;
  private static final Integer IDLE_DELAY_IN_MINUTES = 3;
  private static final Integer MAXIMUM_DELAY_IN_MINUTES = 10;
  private static final String HELD_SIGNATURE_LOG = 'AsyncJob: an executor with the same signature is already queued, or an aborted one holds it until its delay ends; enqueue skipped';

  @IsTest
  static void givenNoDelaySignatureTaken_whenWakeUp_thenRejectedAsDuplicate() {
    // Arrange
    ApexJobTransactionContext.reset();
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.isRunningSpy.returns(false);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    enqueueExecutorWithSignatureDelay(NO_DELAY_IN_MINUTES);
    sut.wakeUp();
    Test.stopTest();

    // Assert
    Expect.that(mocks.debugSpy).hasBeenCalledWith(HELD_SIGNATURE_LOG);
  }

  @IsTest
  static void givenSystemDisabled_whenEnqueue_thenReturnsNullWithoutCheckingLeaseOrAlive() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(false);
    mocks.getEnqueueDelayInMinutesSpy.returns(IDLE_DELAY_IN_MINUTES);
    mocks.isHeldByOtherThanSpy.returns(false);
    mocks.isAliveSpy.returns(false);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueue();
    Test.stopTest();

    // Assert
    Assert.isNull(result, 'a disabled engine must not enqueue');
    Expect.that(mocks.isHeldByOtherThanSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenNoIdleDelay_whenEnqueue_thenEnqueued() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(NO_DELAY_IN_MINUTES);
    mocks.isHeldByOtherThanSpy.returns(false);
    mocks.isAliveSpy.returns(false);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueue();
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'a zero idle delay is valid and must enqueue');
  }

  @IsTest
  static void givenTenMinuteIdleDelay_whenEnqueue_thenEnqueued() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.isSystemEnabledSpy.returns(true);
    mocks.getEnqueueDelayInMinutesSpy.returns(MAXIMUM_DELAY_IN_MINUTES);
    mocks.isHeldByOtherThanSpy.returns(false);
    mocks.isAliveSpy.returns(false);
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner(mocks.factoryStub);

    // Act
    Test.startTest();
    final Id result = sut.enqueue();
    Test.stopTest();

    // Assert
    Assert.isNotNull(result, 'the maximum idle delay is valid and must enqueue');
  }

  private static Id enqueueExecutorWithSignatureDelay(final Integer delayInMinutes) {
    final AsyncOptions options = new AsyncOptions();
    options.MinimumQueueableDelayInMinutes = delayInMinutes;
    options.DuplicateSignature = QueueableDuplicateSignature.Builder().addInteger(delayInMinutes).addString(AsyncApexJobExecutor.class.getName()).build();
    return System.enqueueJob(new AsyncApexJobExecutor(), options);
  }
}
