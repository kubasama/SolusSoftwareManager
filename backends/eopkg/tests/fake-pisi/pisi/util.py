def parse_package_name(name):
    return name[:-len(".eopkg")].rsplit("-", 4)[0], ""
