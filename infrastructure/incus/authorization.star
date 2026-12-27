# Decides for every restricted or metrics certificate; everything not granted here is denied.
def authorize(details, object, entitlement):
    certificate = details.Certificate
    if certificate.type == "metrics":
        return details.Path == "/1.0/metrics"

    kind, name = object.split(":", 1)
    if kind in ("server", "storage_pool"):
        return entitlement in ("can_view", "can_view_metrics", "can_view_resources")
    if name.split("/")[0] not in certificate.projects:
        return False

    # GET reads the console log; attaching is a POST.
    if entitlement == "can_access_console":
        return details.Method == "GET"
    if kind == "instance" and entitlement in ("can_access_files", "can_connect_sftp", "can_exec", "can_update_state"):
        return True
    return entitlement in ("can_view", "can_view_events", "can_view_operations")
