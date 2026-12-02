@IsTest
private class JobExecutorQueueableSpawnerContextTest {
  private static final Integer NO_DELAY_IN_MINUTES = 0;
  private static final Integer NO_EXECUTOR = 0;
  private static final Integer ONE_EXECUTOR = 1;

  @IsTest
  static void givenEnabledEngine_whenWakeUpFromTest_thenOneExecutorEnqueued() {
    // Arrange
    ApexJobTransactionContext.reset();
    enableEngine();
    final JobExecutorQueueableSpawner sut = new JobExecutorQueueableSpawner();

    // Act
    Test.startTest();
    sut.wakeUp();
    final Integer result = countExecutors();
    abortExecutors();
    Test.stopTest();

    // Assert
    Assert.areEqual(ONE_EXECUTOR, result, 'a wake-up from a plain context must enqueue one executor');
  }

  @IsTest
  static void givenFutureContext_whenWakeUp_thenNoExecutorEnqueued() {
    // Arrange
    ApexJobTransactionContext.reset();
    enableEngine();

    // Act
    Test.startTest();
    wakeUpFromFuture();
    Test.stopTest();
    final Integer result = countExecutors();

    // Assert
    Assert.areEqual(NO_EXECUTOR, result, 'a wake-up from a future method must not enqueue an executor');
  }

  @IsTest
  static void givenBatchContext_whenWakeUp_thenNoExecutorEnqueued() {
    // Arrange
    ApexJobTransactionContext.reset();
    enableEngine();

    // Act
    Test.startTest();
    Database.executeBatch(new WakeUpBatch());
    Test.stopTest();
    final Integer result = countExecutors();

    // Assert
    Assert.areEqual(NO_EXECUTOR, result, 'a wake-up from a batch must not enqueue an executor');
  }

  @IsTest
  static void givenQueueableContext_whenEnqueue_thenNoExecutorEnqueued() {
    // Arrange
    ApexJobTransactionContext.reset();
    enableEngine();

    // Act
    Test.startTest();
    System.enqueueJob(new EnqueuingQueueable());
    Test.stopTest();
    final Integer result = countExecutors();

    // Assert
    Assert.areEqual(NO_EXECUTOR, result, 'an enqueue from a queueable must not enqueue an executor');
  }

  // A future context can only be entered through an @Future method; it is the one way to pin the System.isFuture() guard.
  @SuppressWarnings('PMD.AvoidFutureAnnotation')
  @Future
  private static void wakeUpFromFuture() {
    new JobExecutorQueueableSpawner().wakeUp();
  }

  private static void enableEngine() {
    insert as system new ApexJobConfig__c(Enabled__c = true);
  }

  private static void abortExecutors() {
    for (AsyncApexJob executor : [SELECT Id FROM AsyncApexJob WHERE JobType = 'Queueable' AND ApexClass.Name = 'AsyncApexJobExecutor' WITH SYSTEM_MODE]) {
      System.abortJob(executor.Id);
    }
  }

  private static Integer countExecutors() {
    return [SELECT COUNT() FROM AsyncApexJob WHERE JobType = 'Queueable' AND ApexClass.Name = 'AsyncApexJobExecutor' WITH SYSTEM_MODE];
  }

  private class EnqueuingQueueable implements Queueable {
    public void execute(final QueueableContext context) {
      new JobExecutorQueueableSpawner().enqueue(NO_DELAY_IN_MINUTES);
    }
  }
}
