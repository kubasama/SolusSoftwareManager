/* Adds the getsolus/3rd-party recipes to the eopkg backend, when it is registered. */
namespace SolusSM.ThirdParty {

    public void register (BackendRegistry reg, string? root) {
        reg.when_registered ((b) => {
            var eopkg = b as Eopkg.EopkgBackend;
            if (eopkg == null) return;
            eopkg.add_origin_provider (root == null ? new Recipes () : new Recipes (Path.build_filename (root, "3rd-party")));
        });
    }
}
