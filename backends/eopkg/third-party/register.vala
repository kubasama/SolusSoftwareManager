/* Adds the getsolus/3rd-party recipes to the eopkg backend, registered just before. */
namespace SolSM.ThirdParty {

    public void register (BackendRegistry reg, string? root) {
        var eopkg = reg.get_backend ("eopkg") as Eopkg.EopkgBackend;
        if (eopkg == null) return;   // no eopkg on this system
        eopkg.add_origin_provider (root == null ? new Recipes () : new Recipes (Path.build_filename (root, "3rd-party")));
    }
}
