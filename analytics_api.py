"""Shared contract for the read-only statistics RPC."""

ANALYTICS_RPC = 'rpc/opticompt_analytics_summary'
ANALYTICS_TIMEOUT = 4
_SUMMARY_FIELDS = ('page_totals', 'pages', 'articles', 'resources', 'trend')


def is_analytics_summary(value):
    return isinstance(value, dict) and value.get('version') == 1 and all(
        field in value for field in _SUMMARY_FIELDS
    )
