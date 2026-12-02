public without sharing class ThroughputProbeProcessor implements ApexJob {
  public ApexJobResult execute(final ApexJobContext context) {
    for (Object argument : context.arguments) {
      burn((Integer) argument);
    }
    return new ApexJobResult(ApexJobStatus.SUCCESS);
  }

  // A wall-clock busy-wait spends CPU at about 1:1, so t is both the item's run time and its CPU cost.
  private static void burn(final Integer milliseconds) {
    final Long deadline = System.currentTimeMillis() + milliseconds;
    Long spins = 0;
    while (System.currentTimeMillis() < deadline) {
      spins++;
    }
  }
}
