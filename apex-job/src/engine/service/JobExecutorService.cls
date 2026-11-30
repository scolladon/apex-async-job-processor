public interface JobExecutorService {
  Boolean isRunning(Id jobExecutorToExclude);
  Boolean isProcessing(Id jobExecutorToExclude);
  Boolean isAlive(Id jobExecutorToExclude);
}
