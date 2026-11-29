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
}
