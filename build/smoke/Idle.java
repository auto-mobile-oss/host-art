/** Fills 160 MB, drops it and collects, twice, and says "idle" for smoke.sh to look at the process's memory. */
public class Idle {
  static byte[][] kept;

  static void fill() {
    kept = new byte[1280][];
    for (int i = 0; i < kept.length; i++) {
      kept[i] = new byte[(i & 1) == 0 ? 1 << 10 : 255 << 10]; // Regions of the heap, and the large object space.
      for (int at = 0; at < kept[i].length; at += 512) {
        if (kept[i][at] != 0) throw new AssertionError("new memory at " + at + " holds " + kept[i][at]);
        kept[i][at] = 1;
      }
    }
  }

  public static void main(String[] args) throws Exception {
    for (int i = 0; i < 2; i++) {
      fill();
      kept = null;
      System.gc();
      System.runFinalization();
      System.gc();
    }
    System.out.println("idle");
    System.out.flush();
    Thread.sleep(20_000);
  }
}
