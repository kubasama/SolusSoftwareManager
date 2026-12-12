/* Assertions shared by the tests. */
namespace SolusSM.Test {
    public int failures = 0;

    public void check (bool ok, string what) {
        if (ok) return;
        failures++;
        print ("  FAIL: %s\n", what);
    }

    public string names (GenericArray<Package> l) {
        string[] n = {};
        foreach (var p in l) n += p.name;
        return string.joinv (",", n);
    }

    public int finish (string suite) {
        print ("%s: %s\n", suite, failures == 0 ? "OK" : "%d failure(s)".printf (failures));
        return failures == 0 ? 0 : 1;
    }
}
