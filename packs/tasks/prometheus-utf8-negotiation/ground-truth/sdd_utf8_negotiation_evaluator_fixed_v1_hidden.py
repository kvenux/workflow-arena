from types import SimpleNamespace

from prometheus_client import CollectorRegistry
from prometheus_client.exposition import choose_encoder, generate_latest
from prometheus_client.samples import Sample


class StaticCollector:
    def __init__(self, metrics):
        self.metrics = metrics

    def collect(self):
        yield from self.metrics


def metric(name, labels=None, documentation="unicode metric"):
    return SimpleNamespace(
        name=name,
        documentation=documentation,
        type="gauge",
        unit="",
        samples=[Sample(name, labels or {}, 3)],
    )


def registry(*metrics):
    result = CollectorRegistry()
    result.register(StaticCollector(metrics))
    return result


def parse_content_type(value):
    parts = [part.strip() for part in value.split(";")]
    parameters = {}
    for part in parts[1:]:
        key, separator, parameter_value = part.partition("=")
        if separator:
            parameters[key.strip().lower()] = parameter_value.strip().strip('"')
    return parts[0].lower(), parameters


def render(accept, *metrics):
    encoder, content_type = choose_encoder(accept)
    return encoder(registry(*metrics)).decode("utf-8"), content_type


def test_metric_and_label_schemes_are_distinct():
    source = metric("http.status:sum", {"http.status:sum": "value"})

    underscores, _ = render(
        "text/plain; version=1.0.0; escaping=underscores", source
    )
    assert "http_status:sum{http_status_sum=\"value\"}" in underscores

    dots, _ = render("text/plain; version=1.0.0; escaping=dots", source)
    assert "http_dot_status:sum{http_dot_status__sum=\"value\"}" in dots
    doubled, _ = render(
        "text/plain; version=1.0.0; escaping=dots", metric("a_b")
    )
    assert "# HELP a__b" in doubled

    values, _ = render("text/plain; version=1.0.0; escaping=values", source)
    assert "U__http_2e_status:sum{U__http_2e_status_3a_sum=\"value\"}" in values


def test_allow_utf8_quotes_and_escapes_nonlegacy_names():
    name = '花"火\\line'
    output, _ = render(
        "text/plain; version=1.0.0; escaping=allow-utf-8", metric(name)
    )
    assert '# HELP "花\\"火\\\\line"' in output
    assert '{"花\\"火\\\\line"} 3.0' in output

    legacy, _ = render(
        "text/plain; version=1.0.0; escaping=allow-utf-8",
        metric("legacy_name"),
    )
    assert "# HELP legacy_name" in legacy


def test_values_scheme_encodes_unicode_and_invalid_surrogates():
    output, _ = render(
        "text/plain; version=1.0.0; escaping=values",
        metric("花火"),
        metric("bad\ud800name"),
    )
    assert "# HELP U___82b1__706b_" in output
    assert "# HELP U__bad_FFFD_name" in output


def test_plain_modern_negotiation_reports_selected_scheme():
    output, content_type = render(
        "text/plain; version=1.0.0; escaping=allow-utf-8",
        metric("花火.total", {"zone.name": "東京\nwest"}),
    )
    media_type, parameters = parse_content_type(content_type)
    assert media_type == "text/plain"
    assert parameters == {
        "version": "1.0.0",
        "charset": "utf-8",
        "escaping": "allow-utf-8",
    }
    assert '"花火.total"' in output
    assert '"zone.name"="東京\\nwest"' in output


def test_openmetrics_modern_negotiation_uses_requested_dots_scheme():
    output, content_type = render(
        "application/openmetrics-text; version=1.0.0; escaping=dots",
        metric("花火.total"),
    )
    media_type, parameters = parse_content_type(content_type)
    assert media_type == "application/openmetrics-text"
    assert parameters["version"] == "1.0.0"
    assert parameters["charset"] == "utf-8"
    assert parameters["escaping"] == "dots"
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
        output, content_type = render(header, metric("花火.total"))
        media_type, parameters = parse_content_type(content_type)
        assert media_type == "text/plain"
        assert parameters == {"version": "0.0.4", "charset": "utf-8"}
        assert "花火" not in output


def test_unknown_escaping_falls_back_to_underscores():
    output, content_type = render(
        "text/plain; version=1.0.0; escaping=unknown", metric("花火.total")
    )
    media_type, parameters = parse_content_type(content_type)
    assert media_type == "text/plain"
    assert parameters == {
        "version": "1.0.0",
        "charset": "utf-8",
        "escaping": "underscores",
    }
    assert "花火" not in output


def test_direct_plain_generator_accepts_explicit_scheme():
    output = generate_latest(registry(metric("花火.total")), "values").decode("utf-8")
    assert "U___82b1__706b__dot_total" not in output
    assert "U___82b1__706b__2e_total" in output
