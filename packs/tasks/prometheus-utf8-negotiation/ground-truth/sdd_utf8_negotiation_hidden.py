from prometheus_client import CollectorRegistry
from prometheus_client.core import Metric
from prometheus_client.exposition import choose_encoder, generate_latest
from prometheus_client.openmetrics import exposition as openmetrics


class UnicodeCollector:
    def collect(self):
        metric = Metric("花火.total", "unicode metric", "gauge")
        metric.add_sample("花火.total", {"zone.name": "東京\nwest"}, 3)
        yield metric


def registry():
    result = CollectorRegistry()
    result.register(UnicodeCollector())
    return result


def test_metric_and_label_schemes_are_distinct():
    name = "http.status:sum_total"
    assert openmetrics.escape_metric_name(name, openmetrics.UNDERSCORES) == "http_status:sum_total"
    assert openmetrics.escape_label_name(name, openmetrics.UNDERSCORES) == "http_status_sum_total"
    assert openmetrics.escape_metric_name(name, openmetrics.DOTS) == "http_dot_status:sum__total"
    assert openmetrics.escape_metric_name(name, openmetrics.VALUES) == "U__http_2e_status:sum__total"


def test_allow_utf8_quotes_and_escapes_nonlegacy_names():
    escaped = openmetrics.escape_metric_name('花"火\\line', openmetrics.ALLOWUTF8)
    assert escaped == '"花\\"火\\\\line"'
    assert openmetrics.escape_metric_name("legacy_name", openmetrics.ALLOWUTF8) == "legacy_name"


def test_values_scheme_encodes_unicode_and_invalid_surrogates():
    assert openmetrics.escape_metric_name("花火", openmetrics.VALUES) == "U___82b1__706b_"
    assert openmetrics.escape_metric_name("bad\ud800name", openmetrics.VALUES) == "U__bad_FFFD_name"


def test_plain_modern_negotiation_reports_selected_scheme():
    encoder, content_type = choose_encoder("text/plain; version=1.0.0; escaping=allow-utf-8")
    assert content_type == "text/plain; version=1.0.0; charset=utf-8; escaping=allow-utf-8"
    output = encoder(registry()).decode("utf-8")
    assert '"花火.total"' in output
    assert '"zone.name"="東京\\nwest"' in output


def test_openmetrics_modern_negotiation_uses_requested_dots_scheme():
    encoder, content_type = choose_encoder(
        "application/openmetrics-text; version=1.0.0; escaping=dots"
    )
    assert content_type.endswith("escaping=dots")
    output = encoder(registry()).decode("utf-8")
    assert "花火" not in output
    assert "_dot_" in output
    assert output.endswith("# EOF\n")


def test_old_or_missing_versions_fall_back_to_legacy_plain_text():
    for header in (
        "",
        "text/plain; escaping=allow-utf-8",
        "text/plain; version=0.0.4; escaping=allow-utf-8",
        "application/json; version=1.0.0; escaping=allow-utf-8",
    ):
        encoder, content_type = choose_encoder(header)
        assert content_type == "text/plain; version=0.0.4; charset=utf-8"
        assert "花火" not in encoder(registry()).decode("utf-8")


def test_unknown_escaping_falls_back_to_underscores():
    encoder, content_type = choose_encoder("text/plain; version=1.0.0; escaping=unknown")
    assert content_type.endswith("escaping=underscores")
    output = encoder(registry()).decode("utf-8")
    assert "花火" not in output


def test_direct_plain_generator_accepts_explicit_scheme():
    output = generate_latest(registry(), escaping=openmetrics.VALUES).decode("utf-8")
    assert "U___82b1__706b__dot_total" not in output
    assert "U___82b1__706b__2e_total" in output
