import xml.etree.ElementTree as ET
from pisi import context


def read():
    return ET.parse(context.config.info_dir() + "/repos").getroot()


class RepoDB:
    def get_repo_url(self, name):
        return next(r.findtext("Url") for r in read().findall("Repo") if r.findtext("Name") == name)
