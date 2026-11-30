@IsTest
private class ExecutorLeaseImplTest {
  private static final Integer FRESH_AGE_IN_SECONDS = -30;
  private static final Integer STALE_AGE_IN_SECONDS = -90;
  private static final Integer CUSTOM_ENQUEUE_DELAY = 7;
  private static final Integer GRACE_AGE_IN_MINUTES = -ApexJobConstant.EXECUTOR_LEASE_GRACE_MINUTES;
  private static final String HOLD_FAILED_PREFIX = 'AsyncJob: executor lease hold failed for job ';
  private static final String RELEASE_FAILED_PREFIX = 'AsyncJob: executor lease release failed for job ';
  private static final String NOT_AN_ID = 'not-an-id';

  @IsTest
  static void givenLeaseWithinGrace_whenIsHeldByOtherThan_thenTrue() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(leaseConfig(jobId(), System.now().addSeconds(FRESH_AGE_IN_SECONDS)));
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    final Boolean result = sut.isHeldByOtherThan(jobId());

    // Assert
    Assert.isTrue(result, 'A fresh lease held by another job should be reported');
  }

  @IsTest
  static void givenLeaseOlderThanGrace_whenIsHeldByOtherThan_thenFalse() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(leaseConfig(jobId(), System.now().addSeconds(STALE_AGE_IN_SECONDS)));
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    final Boolean result = sut.isHeldByOtherThan(jobId());

    // Assert
    Assert.isFalse(result, 'A lease older than the grace should be ignored');
  }

  @IsTest
  static void givenLeaseHeldByExcludedJob_whenIsHeldByOtherThan_thenFalse() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    final Id holder = jobId();
    mocks.getConfigSpy.returns(leaseConfig(holder, System.now().addSeconds(FRESH_AGE_IN_SECONDS)));
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    final Boolean result = sut.isHeldByOtherThan(holder);

    // Assert
    Assert.isFalse(result, 'The excluded job should not see its own lease as foreign');
  }

  @IsTest
  static void givenNoLease_whenIsHeldByOtherThan_thenFalse() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(new ApexJobConfig__c());
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    final Boolean result = sut.isHeldByOtherThan(jobId());

    // Assert
    Assert.areEqual(false, result, 'No lease means nobody holds it');
  }

  @IsTest
  static void givenLeaseExactlyGraceOld_whenIsHeldByOtherThan_thenFalse() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(leaseConfig(jobId(), System.now().addMinutes(GRACE_AGE_IN_MINUTES)));
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    final Boolean result = sut.isHeldByOtherThan(jobId());

    // Assert
    Assert.areEqual(false, result, 'A lease as old as the grace should be ignored');
  }

  @IsTest
  static void givenFreshLease_whenIsHeldByOtherThanNull_thenTrue() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(leaseConfig(jobId(), System.now().addSeconds(FRESH_AGE_IN_SECONDS)));
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    final Boolean result = sut.isHeldByOtherThan(null);

    // Assert
    Assert.isTrue(result, 'A null job id excludes nobody');
  }

  @IsTest
  static void givenOrgDefaults_whenHoldFor_thenLeaseNamesJobWithFreshSince() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true);
    final Id holder = jobId();
    final Datetime before = System.now().addSeconds(-1);
    final ExecutorLease sut = new ExecutorLeaseImpl();

    // Act
    sut.holdFor(holder);

    // Assert
    final ApexJobConfig__c result = ApexJobConfig__c.getOrgDefaults();
    Assert.areEqual(String.valueOf(holder), result.ExecutorLeaseJobId__c, 'The lease should name the job');
    Assert.isTrue(result.ExecutorLeaseSince__c >= before, 'The lease should start now');
  }

  @IsTest
  static void givenHoldFor_whenWritten_thenOnlyLeaseFieldsChange() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true, EnqueueDelayOutsideBusinessHours__c = CUSTOM_ENQUEUE_DELAY);
    final ExecutorLease sut = new ExecutorLeaseImpl();

    // Act
    sut.holdFor(jobId());

    // Assert
    final ApexJobConfig__c result = ApexJobConfig__c.getOrgDefaults();
    Assert.isTrue(result.Enabled__c, 'The enabled flag should be untouched');
    Assert.areEqual(CUSTOM_ENQUEUE_DELAY, result.EnqueueDelayOutsideBusinessHours__c, 'The admin delay should be untouched');
    Assert.isNotNull(result.ExecutorLeaseJobId__c, 'The lease should be set');
  }

  @IsTest
  static void givenNoOrgDefaults_whenHoldFor_thenNoRowCreated() {
    // Arrange
    final ExecutorLease sut = new ExecutorLeaseImpl();

    // Act
    sut.holdFor(jobId());

    // Assert
    Assert.areEqual(0, [SELECT COUNT() FROM ApexJobConfig__c WITH SYSTEM_MODE], 'No config row should be created');
  }

  @IsTest
  static void givenOrgDefaultsWithoutId_whenHoldFor_thenNeitherChecksDmlRoomNorLogs() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(new ApexJobConfig__c());
    mocks.hasDmlRoomSpy.returns(true);
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    sut.holdFor(jobId());

    // Assert
    Expect.that(mocks.hasDmlRoomSpy).hasNotBeenCalled();
    Expect.that(mocks.errorSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenNoDmlRoom_whenHoldFor_thenSkipsWriteAndLogsError() {
    // Arrange
    insert as system new ApexJobConfig__c(Enabled__c = true);
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(ApexJobConfig__c.getOrgDefaults());
    mocks.hasDmlRoomSpy.returns(false);
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    final Id holder = jobId();

    // Act
    sut.holdFor(holder);

    // Assert
    Expect.that(mocks.errorSpy).hasBeenCalledTimes(1);
    Assert.isTrue(((String) mocks.errorSpy.getArguments(0).get(0)).contains(holder), 'The skip line should name the job');
    Assert.isNull(ApexJobConfig__c.getOrgDefaults().ExecutorLeaseJobId__c, 'The lease should not be written');
  }

  @IsTest
  static void givenLeaseHeldByParent_whenReleaseFor_thenCleared() {
    // Arrange
    final Id parent = jobId();
    insert as system new ApexJobConfig__c(Enabled__c = true, ExecutorLeaseJobId__c = parent, ExecutorLeaseSince__c = System.now());
    final ExecutorLease sut = new ExecutorLeaseImpl();

    // Act
    sut.releaseFor(parent);

    // Assert
    final ApexJobConfig__c result = ApexJobConfig__c.getOrgDefaults();
    Assert.isNull(result.ExecutorLeaseJobId__c, 'The lease job should be cleared');
    Assert.isNull(result.ExecutorLeaseSince__c, 'The lease start should be cleared');
  }

  @IsTest
  static void givenLeaseHeldByOtherJob_whenReleaseFor_thenLeaseKept() {
    // Arrange
    final Id holder = jobId();
    insert as system new ApexJobConfig__c(Enabled__c = true, ExecutorLeaseJobId__c = holder, ExecutorLeaseSince__c = System.now());
    final ExecutorLease sut = new ExecutorLeaseImpl();

    // Act
    sut.releaseFor(jobId());

    // Assert
    Assert.areEqual(String.valueOf(holder), ApexJobConfig__c.getOrgDefaults().ExecutorLeaseJobId__c, 'Another job lease should be kept');
  }

  @IsTest
  static void givenNullParent_whenReleaseFor_thenLeaseKept() {
    // Arrange
    final Id holder = jobId();
    insert as system new ApexJobConfig__c(Enabled__c = true, ExecutorLeaseJobId__c = holder, ExecutorLeaseSince__c = System.now());
    final ExecutorLease sut = new ExecutorLeaseImpl();

    // Act
    sut.releaseFor(null);

    // Assert
    Assert.areEqual(String.valueOf(holder), ApexJobConfig__c.getOrgDefaults().ExecutorLeaseJobId__c, 'A null parent should free nothing');
  }

  // Spec: a subscriber trigger fired by the write-back can spend the Finalizer's DML budget. A release DML past
  // the limit throws an uncatchable LimitException that rolls the whole Finalizer back: no result recorded, no
  // re-enqueue, and the same requests re-run at attempt 0 forever (scripts/probes/finalizer-budget). Skipping the
  // release keeps the results; the lease then expires after its grace and the chain resumes.
  @IsTest
  static void givenNoDmlRoom_whenReleaseFor_thenKeepsLeaseAndLogsError() {
    // Arrange
    final Id parent = jobId();
    insert as system new ApexJobConfig__c(Enabled__c = true, ExecutorLeaseJobId__c = parent, ExecutorLeaseSince__c = System.now());
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(ApexJobConfig__c.getOrgDefaults());
    mocks.hasDmlRoomSpy.returns(false);
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    sut.releaseFor(parent);

    // Assert
    Expect.that(mocks.errorSpy).hasBeenCalledTimes(1);
    Assert.isTrue(((String) mocks.errorSpy.getArguments(0).get(0)).contains(parent), 'The skip line should name the parent job');
    Assert.areEqual(String.valueOf(parent), ApexJobConfig__c.getOrgDefaults().ExecutorLeaseJobId__c, 'The lease should be left to expire');
  }

  @IsTest
  static void givenNoLeaseAndNullJob_whenReleaseFor_thenNothingChecked() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(new ApexJobConfig__c());
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    sut.releaseFor(null);

    // Assert
    Expect.that(mocks.hasDmlRoomSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenNoLease_whenReleaseForJob_thenNothingChecked() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(new ApexJobConfig__c());
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    sut.releaseFor(jobId());

    // Assert
    Expect.that(mocks.hasDmlRoomSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenMalformedLeaseAndNullJob_whenReleaseFor_thenReturnsWithoutParsing() {
    // Arrange
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(new ApexJobConfig__c(ExecutorLeaseJobId__c = NOT_AN_ID));
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    sut.releaseFor(null);

    // Assert
    Expect.that(mocks.hasDmlRoomSpy).hasNotBeenCalled();
  }

  @IsTest
  static void givenReleaseWriteThrows_whenReleaseFor_thenLogsErrorAndReturns() {
    // Arrange
    final Id parent = jobId();
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(new ApexJobConfig__c(Id = TestDataFactory.generateUniqueFakeId(ApexJobConfig__c.SObjectType), ExecutorLeaseJobId__c = parent, ExecutorLeaseSince__c = System.now()));
    mocks.hasDmlRoomSpy.returns(true);
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    sut.releaseFor(parent);

    // Assert
    Expect.that(mocks.errorSpy).hasBeenCalledTimes(1);
    final String logged = (String) mocks.errorSpy.getArguments(0).get(0);
    Assert.isTrue(logged.startsWith(RELEASE_FAILED_PREFIX + parent + ': ' + new DmlException().getTypeName() + ': '), logged);
  }

  @IsTest
  static void givenHoldWriteThrows_whenHoldFor_thenLogsErrorNamingJob() {
    // Arrange
    final Id holder = jobId();
    final ApexJobTestMock mocks = new ApexJobTestMock();
    mocks.getConfigSpy.returns(new ApexJobConfig__c(Id = TestDataFactory.generateUniqueFakeId(ApexJobConfig__c.SObjectType)));
    mocks.hasDmlRoomSpy.returns(true);
    final ExecutorLease sut = new ExecutorLeaseImpl(mocks.factoryStub);

    // Act
    sut.holdFor(holder);

    // Assert
    Expect.that(mocks.errorSpy).hasBeenCalledTimes(1);
    final String logged = (String) mocks.errorSpy.getArguments(0).get(0);
    Assert.isTrue(logged.startsWith(HOLD_FAILED_PREFIX + holder + ': ' + new DmlException().getTypeName() + ': '), logged);
  }

  private static Id jobId() {
    return TestDataFactory.generateUniqueFakeId(AsyncApexJob.SObjectType);
  }

  private static ApexJobConfig__c leaseConfig(final Id holder, final Datetime since) {
    return new ApexJobConfig__c(ExecutorLeaseJobId__c = holder, ExecutorLeaseSince__c = since);
  }
}
