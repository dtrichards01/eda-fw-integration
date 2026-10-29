"""EDA Intent API shim so translators run locally without Config Engine.

The Store intent runner only allows app modules and eda_common. It does not
provide the Python standard library.
"""


class Recorder:
    def __init__(self, inner=None):
        self.inner = inner
        self.emitted = []

    def Schema(self, group, version, kind):
        build = getattr(self.inner, "Schema", None)
        if build is not None:
            return build(group=group, version=version, kind=kind)
        return {"group": group, "version": version, "kind": kind}

    def update_cr(self, **kwargs):
        self.emitted.append(kwargs)
        if self.inner is not None:
            return self.inner.update_cr(**kwargs)
        return kwargs

    def get_cr(self, *args, **kwargs):
        if self.inner is not None:
            return self.inner.get_cr(*args, **kwargs)
        return None


try:
    import eda_common as _eda
except ImportError:
    _eda = None

eda = Recorder(_eda)


def emit_cr(body, status=None):
    """Send one CR to the intent engine. The engine needs an eda.Schema."""
    meta = body.get("metadata") or {}
    api = body.get("apiVersion") or ""
    group, _, version = api.partition("/")
    kwargs = {
        "schema": eda.Schema(group=group, version=version, kind=body.get("kind")),
        "name": meta.get("name"),
        "ns": meta.get("namespace"),
        "spec": body.get("spec") or {},
    }
    labels = meta.get("labels")
    if labels:
        kwargs["labels"] = labels
    if status is not None:
        kwargs["status"] = status
    eda.update_cr(**kwargs)
    return kwargs
