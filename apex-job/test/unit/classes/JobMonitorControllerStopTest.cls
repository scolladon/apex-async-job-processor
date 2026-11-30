@IsTest
private class JobMonitorControllerStopTest {
  private static final String MANAGE_ENGINE_PERMISSION = 'Manage_Async_Job_Engine';
  private static final String ADMIN_PERMISSION_SET = 'AdminAsyncJob';
  private static final Integer EXECUTOR_DELAY_IN_MINUTES = 5;
  private static final Datetime LEASE_SINCE = Datetime.newInstanceGmt(2026, 1, 15, 10, 30, 0);

  private static User createEngineManager() {
    final User manager = TestDataFactory.createUserWithTriggerBypass();
    TestDataFactory.assignPermissionSet(manager.Id, ADMIN_PERMISSION_SET);
    return manager;
  }

  private static Id enqueueDelayedExecutor() {
    final AsyncOptions options = new AsyncOptions();
    options.MinimumQueueableDelayInMinutes = EXECUTOR_DELAY_IN_MINUTES;
    return System.enqueueJob(new AsyncApexJobExecutor(), options);
  }

  private static String statusOf(final Id jobId) {
    return [SELECT Status FROM AsyncApexJob WHERE Id = :jobId WITH SYSTEM_MODE].Status;
  }

  @IsTest
  static void givenEnabledEngineAndQueuedExecutor_whenStopEngine_thenEngineDisabledAndExecutorAborted() {
    // Arrange
    final User manager = createEngineManager();
    TestDataFactory.insertAsAdmin(new List<SObject>{ new ApexJobConfig__c(Enabled__c = true) });
    Test.startTest();
    final Id executorId = enqueueDelayedExecutor();
    JobMonitorController.EngineStopResult result;

    // Act
    System.runAs(manager) {
      result = JobMonitorController.stopEngine();
    }

    // Assert
    Assert.isFalse(ApexJobConfig__c.getOrgDefaults().Enabled__c, 'Should disable the engine');
    Assert.areEqual('Aborted', statusOf(executorId), 'Should abort the queued executor');
    Assert.areEqual(1, result.abortedCount, 'Should count the aborted executor');
    Assert.areEqual(0, result.runningCount, 'Should count no running executor');
    Test.stopTest();
  }

  @IsTest
  static void givenMinimumAccessUserWithManagePermissionAndExecutorQueuedByAdmin_whenStopEngine_thenExecutorAborted() {
    // Arrange
    final User operator = TestDataFactory.createMinimumAccessUserWithCustomPermission(MANAGE_ENGINE_PERMISSION);
    TestDataFactory.insertAsAdmin(new List<SObject>{ new ApexJobConfig__c(Enabled__c = true) });
    Test.startTest();
    final Id executorId = enqueueDelayedExecutor();
    JobMonitorController.EngineStopResult result;

    // Act
    System.runAs(operator) {
      result = JobMonitorController.stopEngine();
    }

    // Assert
    Assert.areEqual('Aborted', statusOf(executorId), 'Should abort an executor queued by another user');
    Assert.areEqual(1, result.abortedCount, 'Should count the aborted executor');
    Test.stopTest();
  }

  @IsTest
  static void givenOtherQueueableQueued_whenStopEngine_thenOtherQueueableLeftQueued() {
    // Arrange
    final User manager = createEngineManager();
    TestDataFactory.insertAsAdmin(new List<SObject>{ new ApexJobConfig__c(Enabled__c = true) });
    Test.startTest();
    final AsyncOptions options = new AsyncOptions();
    options.MinimumQueueableDelayInMinutes = EXECUTOR_DELAY_IN_MINUTES;
    final Id otherId = System.enqueueJob(new NoOpQueueable(), options);
    final Id executorId = enqueueDelayedExecutor();
    JobMonitorController.EngineStopResult result;

    // Act
    System.runAs(manager) {
      result = JobMonitorController.stopEngine();
    }

    // Assert
    Assert.areEqual('Queued', statusOf(otherId), 'Should leave a foreign queueable queued');
    Assert.areEqual('Aborted', statusOf(executorId), 'Should abort the executor');
    Assert.areEqual(1, result.abortedCount, 'Should count only the executor');
    System.abortJob(otherId);
    Test.stopTest();
  }

  @IsTest
  static void givenNoLiveExecutor_whenStopEngine_thenEngineDisabledAndNothingAborted() {
    // Arrange
    final User manager = createEngineManager();
    TestDataFactory.insertAsAdmin(new List<SObject>{ new ApexJobConfig__c(Enabled__c = true) });
    JobMonitorController.EngineStopResult result;

    // Act
    System.runAs(manager) {
      result = JobMonitorController.stopEngine();
    }

    // Assert
    Assert.isFalse(ApexJobConfig__c.getOrgDefaults().Enabled__c, 'Should disable the engine');
    Assert.areEqual(0, result.abortedCount, 'Should abort nothing');
    Assert.areEqual(0, result.runningCount, 'Should report no running executor');
  }

  @IsTest
  static void givenLeaseHeld_whenStopEngine_thenLeaseUnchanged() {
    // Arrange
    final User manager = createEngineManager();
    final String leaseJobId = String.valueOf(TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType));
    TestDataFactory.insertAsAdmin(new List<SObject>{ new ApexJobConfig__c(Enabled__c = true, ExecutorLeaseJobId__c = leaseJobId, ExecutorLeaseSince__c = LEASE_SINCE) });

    // Act
    System.runAs(manager) {
      JobMonitorController.stopEngine();
    }

    // Assert
    final ApexJobConfig__c config = ApexJobConfig__c.getOrgDefaults();
    Assert.areEqual(leaseJobId, config.ExecutorLeaseJobId__c, 'Should keep the lease holder');
    Assert.areEqual(LEASE_SINCE, config.ExecutorLeaseSince__c, 'Should keep the lease time');
    Assert.isFalse(config.Enabled__c, 'Should disable the engine');
  }

  @IsTest
  static void givenNoManagePermission_whenStopEngine_thenAuthorizationExceptionAndNothingChanged() {
    // Arrange
    final User nonManager = TestDataFactory.createUserWithTriggerBypass();
    TestDataFactory.insertAsAdmin(new List<SObject>{ new ApexJobConfig__c(Enabled__c = true) });
    Test.startTest();
    final Id executorId = enqueueDelayedExecutor();
    String refusal;

    // Act
    System.runAs(nonManager) {
      try {
        JobMonitorController.stopEngine();
      } catch (JobMonitorController.AuthorizationException ex) {
        refusal = ex.getMessage();
      }
    }

    // Assert
    Assert.areEqual('Missing permission: ' + MANAGE_ENGINE_PERMISSION, refusal, 'Should refuse a user without the permission and name it');
    Assert.isTrue(ApexJobConfig__c.getOrgDefaults().Enabled__c, 'Should leave the engine enabled');
    Assert.areEqual('Queued', statusOf(executorId), 'Should leave the executor queued');
    System.abortJob(executorId);
    Test.stopTest();
  }

  private class NoOpQueueable implements Queueable {
    public void execute(final QueueableContext context) {
      Assert.isNotNull(context, 'a queueable always receives its context');
    }
  }

  private class EngineStatusObserver implements ProcessingExecutorProbe.Observer {
    public Object observe() {
      return JobMonitorController.getEngineStatus().executorCount;
    }
  }

  private class AbortWaitingExecutorsObserver implements ProcessingExecutorProbe.Observer {
    public Object observe() {
      final JobMonitorController.ExecutorAborter sut = new JobMonitorController.ExecutorAborter();
      return sut.abortWaitingExecutors();
    }
  }

  @IsTest
  static void givenRunningExecutor_whenGetEngineStatusFromInsideIt_thenCountsIt() {
    // Arrange
    final ProcessingExecutorProbe.Observer observer = new EngineStatusObserver();

    // Act
    final Object result = ProcessingExecutorProbe.observeWhileProcessing(observer);

    // Assert
    Assert.areEqual(1, result, 'The running executor should be counted by the engine status');
  }

  @IsTest
  static void givenRunningExecutor_whenAbortWaitingExecutorsFromInsideIt_thenCountsItRunningAndAbortsNothing() {
    // Arrange
    final ProcessingExecutorProbe.Observer observer = new AbortWaitingExecutorsObserver();

    // Act
    final JobMonitorController.EngineStopResult result = (JobMonitorController.EngineStopResult) ProcessingExecutorProbe.observeWhileProcessing(observer);

    // Assert
    Assert.areEqual(1, result.runningCount, 'Should count the running executor');
    Assert.areEqual(0, result.abortedCount, 'Should not abort the running executor');
  }

  @IsTest
  static void givenProcessingStatus_whenIsFinishingItsRun_thenTrue() {
    // Arrange
    final JobMonitorController.ExecutorAborter sut = new JobMonitorController.ExecutorAborter();

    // Act
    final Boolean result = sut.isFinishingItsRun('Processing');

    // Assert
    Assert.isTrue(result, 'a Processing executor is left to finish and counted as running');
  }

  @IsTest
  static void givenQueuedStatus_whenIsFinishingItsRun_thenFalse() {
    // Arrange
    final JobMonitorController.ExecutorAborter sut = new JobMonitorController.ExecutorAborter();

    // Act
    final Boolean result = sut.isFinishingItsRun('Queued');

    // Assert
    Assert.isFalse(result, 'a Queued executor is waiting: Stop aborts it and never counts it as running');
  }

  @IsTest
  static void givenPreparingStatus_whenIsFinishingItsRun_thenFalse() {
    // Arrange
    final JobMonitorController.ExecutorAborter sut = new JobMonitorController.ExecutorAborter();

    // Act
    final Boolean result = sut.isFinishingItsRun('Preparing');

    // Assert
    Assert.isFalse(result, 'a Preparing executor is waiting: Stop aborts it and never counts it as running');
  }

  @IsTest
  static void givenHoldingStatus_whenIsFinishingItsRun_thenFalse() {
    // Arrange
    final JobMonitorController.ExecutorAborter sut = new JobMonitorController.ExecutorAborter();

    // Act
    final Boolean result = sut.isFinishingItsRun('Holding');

    // Assert
    Assert.isFalse(result, 'a Holding executor is waiting: Stop aborts it and never counts it as running');
  }
}
