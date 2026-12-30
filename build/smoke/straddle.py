#!/usr/bin/env python3
"""Writes Straddle.java, which gc-linux.sh runs with userfaultfd refused:   straddle.py <classes> <file>

Classes whose map of references is longer than a word, with words of 0 in it, each behind a big method table: many of
them, so that some of those maps lie across the end of a page. To update an object of such a class the mark-compact
collector first puts a page of the class in place (MoveBlackDensePageForUpdate in gc/collector/mark_compact.cc).
"""
import sys
n=int(sys.argv[1]); out=sys.argv[2]
s=['public class Straddle {','  static class Base { Object first; '+''.join(f'public int m{i}() {{ return {i}; }} ' for i in range(700))+'}',
'  static class Wide extends Base { '+''.join(f'int i{i}; ' for i in range(3000))+'}']
for k in range(n): s.append(f'  static class C{k} extends Wide {{ Object last; '+''.join(f'public int x{i}() {{ return {i}; }} ' for i in range(k%23))+'}')
s.append('''  static final java.util.ArrayList<Base> kept = new java.util.ArrayList<>();
  public static void main(String[] a) throws Exception {
    int n = %d, rounds = Integer.parseInt(a[0]);
    java.lang.reflect.Field[] last = new java.lang.reflect.Field[n];
    for (int k = 0; k < n; k++) {
      Class<?> c = Class.forName("Straddle$C" + k);
      last[k] = c.getDeclaredField("last"); last[k].setAccessible(true);
      Base b = (Base) c.getDeclaredConstructor().newInstance();
      b.first = "first " + k; last[k].set(b, "last " + k); kept.add(b);
    }
    for (int r = 0; r < rounds; r++) {
      byte[][] waste = new byte[64][]; for (int i = 0; i < 2000; i++) waste[i & 63] = new byte[1000];
      System.gc();
      for (int k = 0; k < n; k++) {
        if (!("first " + k).equals(kept.get(k).first) || !("last " + k).equals(last[k].get(kept.get(k)))) throw new Error("round " + r + ": " + k + " lost a reference");
      }
    }
    System.out.println("all kept");
  }
}''' % n)
open(out,'w').write('\n'.join(s))
