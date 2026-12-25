"""Runs sol-sm-helper on the real eopkg, with everything in $SANDBOX instead of the system.
usage: real-eopkg-run.py <helper>, the request on stdin"""
import importlib.machinery
import importlib.util
import os
import sys

if __name__ == "__main__":   # eopkg's worker processes load this file again
    sandbox = os.environ["SANDBOX"]
    import pisi
    import pisi.api
    import pisi.blacklist
    import pisi.config
    import pisi.context
    import pisi.util

    first = pisi.config.Options.__init__
    pisi.config.Options.__init__ = lambda self: (first(self), self.__dict__.update(destdir=sandbox))[0]
    pisi.config.Config().set_options(pisi.config.Options())
    assert pisi.context.config.info_dir().startswith(sandbox + "/"), "not in the sandbox"
    pisi.context.can_usysconf = False                  # no system triggers
    pisi.util.systemd_inhibit = lambda reason: (None, None)
    exclude = pisi.blacklist.exclude_from
    pisi.blacklist.exclude_from = lambda packages, path: exclude(packages, sandbox + path)

    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("sol_sm_helper", sys.argv[1])
    spec = importlib.util.spec_from_loader(loader.name, loader)
    helper = importlib.util.module_from_spec(spec)
    loader.exec_module(helper)
    helper.TEST_MODE = True                            # no root needed
    helper.UNFINISHED = sandbox + "/unfinished"
    sys.exit(helper.main(["sol-sm-helper"], trusted=True))
