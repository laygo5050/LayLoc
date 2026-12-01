from Tools.LayLocAudit.audit_project import run_audit


def test_full_ios_project_static_audit_passes():
    report = run_audit()
    assert report["passed"], f"Static project audit failed with issues: {report['issues']}"
    assert report["ios_files_checked"] >= 35
    assert report["zh_keys_count"] == report["en_keys_count"]
