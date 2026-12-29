import java.util.*;
public class GcStress {
  public static void main(String[] a) {
    List<byte[]> keep = new ArrayList<>();
    long sum = 0;
    for (int r = 0; r < 40; r++) {
      for (int i = 0; i < 20000; i++) {
        byte[] b = new byte[512 + (i % 7) * 64];
        b[0] = (byte) i;
        if (i % 3 == 0) keep.add(b);
        sum += b[0];
      }
      if (r % 10 == 9) System.gc();
      if (keep.size() > 150000) keep.subList(0, 75000).clear();
    }
    for (byte[] b : keep) sum += b[0];
    System.out.println("gc stress ok " + sum);
  }
}
