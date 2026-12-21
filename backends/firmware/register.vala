/* Registers device firmware updates; available only when fwupdmgr is installed. */
namespace SolusSM.Firmware {

    public void register (BackendRegistry reg, string? root) {
        if (root == null || Environment.get_variable ("SOLUS_SM_FWUPDMGR") != null)
            reg.register (new FwupdBackend ());
    }
}
