import java.util.concurrent.CountDownLatch;

/** Says that its start is over, as an app does once its first screen is up, and works on: ART then drops what only a start needs. */
public class Started {
  public static void main(String[] args) throws Exception {
    Class<?> vm = Class.forName("dalvik.system.VMRuntime");
    Object runtime = vm.getMethod("getRuntime").invoke(null);
    vm.getMethod("registerAppInfo", String.class, String.class, String.class, String[].class, int.class)
        .invoke(null, "simee.started", "", "", new String[] {System.getProperty("java.class.path")}, 1);
    vm.getMethod("notifyStartupCompleted").invoke(runtime);
    for (int i = 0; i < 15; i++) {
      System.gc();
      CountDownLatch done = new CountDownLatch(1);
      new Thread(done::countDown).start();
      done.await();
      Thread.sleep(100);
    }
    System.out.println("started ok");
  }
}
