@IsTest
@SuppressWarnings('PMD.ExcessivePublicCount')
public class ApexJobTestMock {
  // Stubs
  public ApexJobFactory factoryStub { get; private set; }
  public ApexJobLogger loggerStub { get; private set; }
  public JobSelector selectorStub { get; private set; }
  public JobRepository repositoryStub { get; private set; }
  public JobExecutorSpawner spawnerStub { get; private set; }
  public JobExecutorService executorServiceStub { get; private set; }
  public ExecutorLease executorLeaseStub { get; private set; }
  public JobExecutorFinalizerAttacher finalizerAttacherStub { get; private set; }
  public ApexJobConfigService configServiceStub { get; private set; }
  public LimitService limitServiceStub { get; private set; }
  public ChunkSizeCalculator chunkSizeCalculatorStub { get; private set; }
  public ConsumptionLearner consumptionLearnerStub { get; private set; }
  public JobRequestArgumentParser argumentParserStub { get; private set; }

  // Spies
  public MethodSpy errorSpy { get; private set; }
  public MethodSpy debugSpy { get; private set; }
  public MethodSpy flushSpy { get; private set; }
  public MethodSpy getLoggerSpy { get; private set; }
  public MethodSpy newLoggerSpy { get; private set; }
  public MethodSpy adoptLoggerSpy { get; private set; }
  public MethodSpy selectorSpy { get; private set; }
  public MethodSpy getEligibleJobsSpy { get; private set; }
  public MethodSpy repositorySpy { get; private set; }
  public MethodSpy recordJobExecutionSpy { get; private set; }
  public MethodSpy getJobCandidatesSpy { get; private set; }
  public MethodSpy spawnerSpy { get; private set; }
  public MethodSpy enqueueSpy { get; private set; }
  public MethodSpy finalizerAttacherSpy { get; private set; }
  public MethodSpy attachSpy { get; private set; }
  public MethodSpy configSpy { get; private set; }
  public MethodSpy isSystemEnabledSpy { get; private set; }
  public MethodSpy getEnqueueDelayInMinutesSpy { get; private set; }
  public MethodSpy limitServiceSpy { get; private set; }
  public MethodSpy startSnapshotSpy { get; private set; }
  public MethodSpy stopSnapshotSpy { get; private set; }
  public MethodSpy getAvailableLimitsSpy { get; private set; }
  public MethodSpy hasDmlRoomSpy { get; private set; }
  public MethodSpy getConfigSpy { get; private set; }
  public MethodSpy getMaxPossibleSpy { get; private set; }
  public MethodSpy adjustFromSuccessSpy { get; private set; }
  public MethodSpy adjustFromFailureSpy { get; private set; }
  public MethodSpy adjustFromKillSpy { get; private set; }
  public MethodSpy isRunningSpy { get; private set; }
  public MethodSpy isProcessingSpy { get; private set; }
  public MethodSpy isAliveSpy { get; private set; }
  public MethodSpy enqueueContinuationSpy { get; private set; }
  public MethodSpy enqueueIdleContinuationSpy { get; private set; }
  public MethodSpy getExecutorLeaseSpy { get; private set; }
  public MethodSpy holdForSpy { get; private set; }
  public MethodSpy releaseForSpy { get; private set; }
  public MethodSpy isHeldByOtherThanSpy { get; private set; }
  public MethodSpy parseSpy { get; private set; }

  public ApexJobTestMock() {
    this.stubFactory(Mock.forType(ApexJobFactory.class));
  }

  private void stubFactory(final Mock factoryMock) {
    this.factoryStub = (ApexJobFactory) factoryMock.stub;
    this.stubLoggerAccess(factoryMock);
    this.stubDataCollaborators(factoryMock);
    this.stubRunGuards(factoryMock);
    this.stubLearningCollaborators(factoryMock);
  }

  private void stubLoggerAccess(final Mock factoryMock) {
    final ApexJobLogger logger = this.stubLogger();
    this.getLoggerSpy = factoryMock.spyOn('getLogger');
    this.getLoggerSpy.returns(logger);
    this.newLoggerSpy = factoryMock.spyOn('newLogger');
    this.newLoggerSpy.returns(logger);
    this.adoptLoggerSpy = factoryMock.spyOn('adoptLogger');
  }

  private void stubDataCollaborators(final Mock factoryMock) {
    factoryMock.spyOn('getSelector').returns(this.stubSelector());
    factoryMock.spyOn('getRepository').returns(this.stubRepository());
    factoryMock.spyOn('getFinalizerAttacher').returns(this.stubFinalizerAttacher());
    factoryMock.spyOn('getConfigService').returns(this.stubConfigService());
    factoryMock.spyOn('getLimitService').returns(this.stubLimitService());
  }

  private void stubRunGuards(final Mock factoryMock) {
    this.spawnerSpy = factoryMock.spyOn('getSpawner');
    this.spawnerSpy.returns(this.stubSpawner());
    factoryMock.spyOn('getExecutorService').returns(this.stubExecutorService());
    this.getExecutorLeaseSpy = factoryMock.spyOn('getExecutorLease');
    this.getExecutorLeaseSpy.returns(this.stubExecutorLease());
  }

  private void stubLearningCollaborators(final Mock factoryMock) {
    factoryMock.spyOn('getChunkSizeCalculator').returns(this.stubChunkSizeCalculator());
    factoryMock.spyOn('getConsumptionLearner').returns(this.stubConsumptionLearner());
    factoryMock.spyOn('getArgumentParser').returns(this.stubArgumentParser());
  }

  private ApexJobLogger stubLogger() {
    final Mock loggerMock = Mock.forType(ApexJobLogger.class);
    this.errorSpy = loggerMock.spyOn('error');
    this.debugSpy = loggerMock.spyOn('debug');
    this.flushSpy = loggerMock.spyOn('flush');
    this.loggerStub = (ApexJobLogger) loggerMock.stub;
    return this.loggerStub;
  }

  private JobSelector stubSelector() {
    final Mock selectorMock = Mock.forType(JobSelector.class);
    this.getEligibleJobsSpy = selectorMock.spyOn('getEligibleJobs');
    this.selectorStub = (JobSelector) selectorMock.stub;
    return this.selectorStub;
  }

  private JobRepository stubRepository() {
    final Mock repositoryMock = Mock.forType(JobRepository.class);
    this.recordJobExecutionSpy = repositoryMock.spyOn('recordJobExecution');
    this.getJobCandidatesSpy = repositoryMock.spyOn('getJobCandidates');
    this.repositoryStub = (JobRepository) repositoryMock.stub;
    return this.repositoryStub;
  }

  private JobExecutorSpawner stubSpawner() {
    final Mock spawnerMock = Mock.forType(JobExecutorSpawner.class);
    this.enqueueSpy = spawnerMock.spyOn('enqueue');
    this.enqueueContinuationSpy = spawnerMock.spyOn('enqueueContinuation');
    this.enqueueIdleContinuationSpy = spawnerMock.spyOn('enqueueIdleContinuation');
    this.spawnerStub = (JobExecutorSpawner) spawnerMock.stub;
    return this.spawnerStub;
  }

  private JobExecutorService stubExecutorService() {
    final Mock executorServiceMock = Mock.forType(JobExecutorService.class);
    this.isRunningSpy = executorServiceMock.spyOn('isRunning');
    this.isProcessingSpy = executorServiceMock.spyOn('isProcessing');
    this.isAliveSpy = executorServiceMock.spyOn('isAlive');
    this.executorServiceStub = (JobExecutorService) executorServiceMock.stub;
    return this.executorServiceStub;
  }

  private ExecutorLease stubExecutorLease() {
    final Mock executorLeaseMock = Mock.forType(ExecutorLease.class);
    this.holdForSpy = executorLeaseMock.spyOn('holdFor');
    this.releaseForSpy = executorLeaseMock.spyOn('releaseFor');
    this.isHeldByOtherThanSpy = executorLeaseMock.spyOn('isHeldByOtherThan');
    this.executorLeaseStub = (ExecutorLease) executorLeaseMock.stub;
    return this.executorLeaseStub;
  }

  private JobExecutorFinalizerAttacher stubFinalizerAttacher() {
    final Mock finalizerAttacherMock = Mock.forType(JobExecutorFinalizerAttacher.class);
    this.attachSpy = finalizerAttacherMock.spyOn('attach');
    this.finalizerAttacherStub = (JobExecutorFinalizerAttacher) finalizerAttacherMock.stub;
    return this.finalizerAttacherStub;
  }

  private ApexJobConfigService stubConfigService() {
    final Mock configServiceMock = Mock.forType(ApexJobConfigService.class);
    this.isSystemEnabledSpy = configServiceMock.spyOn('isSystemEnabled');
    this.getEnqueueDelayInMinutesSpy = configServiceMock.spyOn('getEnqueueDelayInMinutes');
    this.getConfigSpy = configServiceMock.spyOn('getConfig');
    this.configServiceStub = (ApexJobConfigService) configServiceMock.stub;
    return this.configServiceStub;
  }

  private LimitService stubLimitService() {
    final Mock limitServiceMock = Mock.forType(LimitService.class);
    this.startSnapshotSpy = limitServiceMock.spyOn('startSnapshot');
    this.stopSnapshotSpy = limitServiceMock.spyOn('stopSnapshot');
    this.getAvailableLimitsSpy = limitServiceMock.spyOn('getAvailableLimits');
    this.hasDmlRoomSpy = limitServiceMock.spyOn('hasDmlRoom');
    this.limitServiceStub = (LimitService) limitServiceMock.stub;
    return this.limitServiceStub;
  }

  private ChunkSizeCalculator stubChunkSizeCalculator() {
    final Mock chunkSizeCalculatorMock = Mock.forType(ChunkSizeCalculator.class);
    this.getMaxPossibleSpy = chunkSizeCalculatorMock.spyOn('getMaxPossible');
    this.chunkSizeCalculatorStub = (ChunkSizeCalculator) chunkSizeCalculatorMock.stub;
    return this.chunkSizeCalculatorStub;
  }

  private ConsumptionLearner stubConsumptionLearner() {
    final Mock consumptionLearnerMock = Mock.forType(ConsumptionLearner.class);
    this.adjustFromSuccessSpy = consumptionLearnerMock.spyOn('adjustFromSuccess');
    this.adjustFromFailureSpy = consumptionLearnerMock.spyOn('adjustFromFailure');
    this.adjustFromKillSpy = consumptionLearnerMock.spyOn('adjustFromKill');
    this.consumptionLearnerStub = (ConsumptionLearner) consumptionLearnerMock.stub;
    return this.consumptionLearnerStub;
  }

  private JobRequestArgumentParser stubArgumentParser() {
    final Mock argumentParserMock = Mock.forType(JobRequestArgumentParser.class);
    this.parseSpy = argumentParserMock.spyOn('parse');
    this.parseSpy.returns(new JobRequestArgumentParser.ParseResult());
    this.argumentParserStub = (JobRequestArgumentParser) argumentParserMock.stub;
    return this.argumentParserStub;
  }
}
