// The platform reports a Queueable Completed while its Finalizer has not committed, and no API or SOQL exposes a pending Finalizer.
// The lease is the engine's own marker of "an executor is still alive", held at the Queueable end and released by its Finalizer.
public interface ExecutorLease {
  Boolean isHeldByOtherThan(Id executorJobId);
  void holdFor(Id queueableJobId);
  void releaseFor(Id parentJobId);
}
