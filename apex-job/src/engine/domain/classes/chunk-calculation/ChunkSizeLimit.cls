public class ChunkSizeLimit {
  private final Decimal value;

  public ChunkSizeLimit(final Decimal value) {
    this.value = value;
  }

  public Decimal cap(final Decimal chunkSize) {
    if (this.isUnset()) {
      return chunkSize;
    }
    return Math.min(chunkSize, this.value);
  }

  private Boolean isUnset() {
    return this.value == null || this.value <= 0;
  }
}
