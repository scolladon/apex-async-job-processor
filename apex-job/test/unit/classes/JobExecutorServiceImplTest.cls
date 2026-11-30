@IsTest
private class JobExecutorServiceImplTest {
  @IsTest
  static void givenService_whenIsRunningWithoutJobs_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    // Act
    final Boolean result = sut.isRunning(null);
    // Assert
    Assert.areEqual(false, result);
  }

  @IsTest
  static void givenMinimumAccessUser_whenIsRunningWithoutJobs_thenFalse() {
    // Arrange
    final User minimumAccessUser = TestDataFactory.createMinimumAccessUser();
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    // Act
    Boolean result;
    System.runAs(minimumAccessUser) {
      result = sut.isRunning(null);
    }
    // Assert
    Assert.isFalse(result, 'Should report no running executor');
  }

  private class DummyQueueable implements Queueable {
    public void execute(QueueableContext context) {
      System.Debug('Just a Statement');
    }
  }

  @IsTest
  static void givenService_whenIsRunningWithOtherQueueable_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    System.enqueueJob(new DummyQueueable());
    // Act
    final Boolean result = sut.isRunning(null);
    Test.stopTest();
    // Assert
    Assert.areEqual(false, result);
  }

  @IsTest
  static void givenService_whenIsRunningWithAsyncExecutorQueued_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    System.enqueueJob(new AsyncApexJobExecutor());
    // Act
    final Boolean result = sut.isRunning(null);
    Test.stopTest();
    // Assert
    Assert.areEqual(false, result);
  }

  @IsTest
  static void givenService_whenIsRunningAfterAsyncExecutorCompleted_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    System.enqueueJob(new AsyncApexJobExecutor());
    Test.stopTest();
    // Act
    final Boolean result = sut.isRunning(null);
    // Assert
    Assert.areEqual(false, result);
  }

  @IsTest
  static void givenService_whenIsRunningWithExcludedJobId_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    final Id enqueuedId = System.enqueueJob(new AsyncApexJobExecutor());
    // Act
    final Boolean result = sut.isRunning(enqueuedId);
    Test.stopTest();
    // Assert
    Assert.areEqual(false, result);
  }

  @IsTest
  static void givenLeaseHeldForCompletedExecutor_whenIsRunning_thenTrue() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = false);
    Test.startTest();
    final Id executorId = System.enqueueJob(new AsyncApexJobExecutor());
    Test.stopTest();
    new ExecutorLeaseImpl().holdFor(executorId);
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    // Act
    final Boolean result = sut.isRunning(null);
    // Assert
    Assert.isTrue(result, 'A fresh lease should report the executor running while its Finalizer is pending');
  }

  @IsTest
  static void givenFreshLeaseOfOtherJob_whenIsProcessing_thenFalse() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = false);
    Test.startTest();
    final Id executorId = System.enqueueJob(new AsyncApexJobExecutor());
    Test.stopTest();
    new ExecutorLeaseImpl().holdFor(executorId);
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    // Act
    final Boolean result = sut.isProcessing(null);
    // Assert
    Assert.isFalse(result, 'isProcessing should ignore the lease');
  }

  @IsTest
  static void givenLeaseHeldByExcludedJob_whenIsRunning_thenFalse() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = false);
    Test.startTest();
    final Id executorId = System.enqueueJob(new AsyncApexJobExecutor());
    Test.stopTest();
    new ExecutorLeaseImpl().holdFor(executorId);
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    // Act
    final Boolean result = sut.isRunning(executorId);
    // Assert
    Assert.isFalse(result, 'The excluded job own lease should not count as another executor');
  }

  @IsTest
  static void givenFreshLease_whenIsRunning_thenNoQueryIssued() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = false);
    Test.startTest();
    final Id executorId = System.enqueueJob(new AsyncApexJobExecutor());
    Test.stopTest();
    new ExecutorLeaseImpl().holdFor(executorId);
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    final Integer queriesBefore = Limits.getQueries();
    // Act
    sut.isRunning(null);
    // Assert
    Assert.areEqual(queriesBefore, Limits.getQueries(), 'A fresh lease should short-circuit the AsyncApexJob query');
  }

  private static Id enqueueDelayedExecutor() {
    final AsyncOptions options = new AsyncOptions();
    options.MinimumQueueableDelayInMinutes = 5;
    return System.enqueueJob(new AsyncApexJobExecutor(), options);
  }

  @IsTest
  static void givenExecutorQueuedWithDelay_whenIsAlive_thenTrue() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    enqueueDelayedExecutor();
    // Act
    final Boolean result = sut.isAlive(null);
    Test.stopTest();
    // Assert
    Assert.isTrue(result, 'A delayed queued executor should count as alive');
  }

  @IsTest
  static void givenAbortedExecutor_whenIsAlive_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    System.abortJob(enqueueDelayedExecutor());
    // Act
    final Boolean result = sut.isAlive(null);
    Test.stopTest();
    // Assert
    Assert.isFalse(result, 'An aborted executor should not count as alive');
  }

  @IsTest
  static void givenOnlyExcludedExecutorQueued_whenIsAlive_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    final Id executorId = enqueueDelayedExecutor();
    // Act
    final Boolean result = sut.isAlive(executorId);
    Test.stopTest();
    // Assert
    Assert.isFalse(result, 'The excluded executor should not count as alive');
  }

  @IsTest
  static void givenOtherQueueableQueued_whenIsAlive_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    System.enqueueJob(new DummyQueueable());
    // Act
    final Boolean result = sut.isAlive(null);
    Test.stopTest();
    // Assert
    Assert.isFalse(result, 'A queueable other than the executor should not count as alive');
  }

  @IsTest
  static void givenCompletedExecutor_whenIsAlive_thenFalse() {
    // Arrange
    final JobExecutorServiceImpl sut = new JobExecutorServiceImpl();
    Test.startTest();
    System.enqueueJob(new AsyncApexJobExecutor());
    Test.stopTest();
    // Act
    final Boolean result = sut.isAlive(null);
    // Assert
    Assert.isFalse(result, 'A completed executor should not count as alive');
  }
}
