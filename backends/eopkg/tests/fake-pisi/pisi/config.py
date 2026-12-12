class Options:
    def __getattr__(self, name):
        return self.__dict__.get(name)
