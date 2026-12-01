"""600 DPI is a model's expanded mode: the one capability convert() reads for it."""

from click.testing import CliRunner

from brother_ql import models as M
from brother_ql.cli import main


def _listed(name):
    out = CliRunner().invoke(main, ["--no-user-config", "models"]).output
    return next(line for line in out.splitlines() if line.split()[0] == name)


def test_models_lists_600dpi_for_a_model_with_expanded_mode():
    assert M.get_model("QL-810W").has_expanded_mode
    assert "600dpi" in _listed("QL-810W")


def test_models_does_not_list_600dpi_for_a_model_without_expanded_mode():
    assert not M.get_model("QL-500").has_expanded_mode
    assert "600dpi" not in _listed("QL-500")


def test_model_spec_has_no_separate_600_dpi_flag():
    assert not hasattr(M.get_model("QL-810W"), "has_600_dpi")
