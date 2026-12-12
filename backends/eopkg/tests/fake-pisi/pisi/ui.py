from contextlib import contextmanager
class PhaseHandle:
    def add_item(self, item_name, total, *, pkg_info=None): pass
    def update_item(self, item_name, completed): pass
    def finish_item(self, item_name): pass
class UI:
    def __init__(self, debuggy=False, verbose=False):
        self.show_debug = debuggy; self.show_verbose = verbose
        self.errors = 0; self.warnings = 0
    def info(self, msg, verbose=False, noln=False): pass
    def warning(self, msg): pass
    def error(self, msg): pass
    def status(self, msg=None): pass
    def confirm(self, msg): return True
    @contextmanager
    def work_phase(self, num_items, op, *, total_units=None):
        yield PhaseHandle()
