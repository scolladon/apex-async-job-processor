public interface JobExecutorSpawner {
  Id enqueue(Integer delayInMinutes);
  Id enqueue();
  Id enqueueContinuation(Id parentJobId);
  Id enqueueIdleContinuation(Id parentJobId);
  void wakeUp();
}
