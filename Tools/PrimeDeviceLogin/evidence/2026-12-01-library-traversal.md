# Successful DE purchase-library traversal, 2026-12-01

## Evidence and executable state

The user supplied the terminal transcript after fetching `experiment/scriptgod-device-login` at code commit `b401a82e18cb318c607370ba3166a903a2a26447` and running:

```bash
python3 /tmp/prime-device-login.py library-all
```

This record uses the supplied terminal output and the helper at that commit. The account session and exported title inventory remained on the user's Mac. The operation lines below preserve the transcript; only the local home-directory prefix in the destination was replaced with `~`.

## Observed result

| Measurement | Result |
| --- | --- |
| Saved device session | Loaded without login or MFA input in this run |
| Startup | HTTP 200; DE marketplace `A1PA6795UKMFR9` |
| Library requests | 23, all HTTP 200 |
| Pages 1-22 | 20 entries per page; indexes 0 through 420 |
| Page 23 | 5 entries at index 440 |
| Sum of per-page entries/source nodes | 445 |
| Exported unique title IDs / entries | 444 / 444 |
| Returned content types | 372 `MOVIE`, 72 `SEASON` |
| Unparsed source nodes | 0 |
| Terminal continuation | `state=end source=resource.paginationModel` |
| Overall result | `enumeration_finished`, `stop_reason=no_next_pagination_model` |
| Export | `~/Library/Application Support/PrimeTVPOC/library.json` |

The 445 per-page entries reduced to 444 exported entries and 444 distinct IDs. Combined with the helper's exact normalized-entry deduplication, this supports one duplicate occurrence across pages. The supplied output does not identify which title repeated.

## Measured continuation contract

The working initial request is `libraryInitial/v2.js`; subsequent requests use `libraryNext/v2.js` on the existing DE API host. `pageType=yvl` is query context, not a local route name. `paginationType=widgets` and `api_path_present=False` were reported for every nonterminal continuation.

The first response carried its continuation at `resource.titles[0].paginationModel`. Subsequent nonterminal responses carried it at `resource.paginationModel`. The helper replayed the current server parameters and added `pageSize=20`. First-page parameter names were `decorationScheme`, `pageId`, `pageType`, `serviceToken`, `startIndex`, `swiftId` and `widgetScheme`; later models no longer supplied the two decoration/widget scheme keys. These absent fields were not carried forward from earlier pages.

This establishes successful traversal of the library response sequence for this account and run, through the server model's end, with no parsing gaps reported. No separate comparison against purchase receipts or another inventory was performed. The successful flow now covers device login, saved-session renewal and purchase-library enumeration. Native app integration, episode expansion and Amazon FairPlay playback are separate implementation steps; this command did not exercise them.

## Supplied operation log

```text
operation=session result=loaded
operation=startup http=200
operation=startup result=marketplace_received marketplace=A1PA6795UKMFR9 market=DE
operation=library http=200
operation=library_page page=1 start_index=0 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.titles[0].paginationModel api_path_present=False pagination_type=widgets parameter_keys=['decorationScheme', 'pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId', 'widgetScheme'] page_type=yvl next_start_index=20 route_source=library_endpoint
operation=library http=200
operation=library_page page=2 start_index=20 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=40 route_source=library_endpoint
operation=library http=200
operation=library_page page=3 start_index=40 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=60 route_source=library_endpoint
operation=library http=200
operation=library_page page=4 start_index=60 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=80 route_source=library_endpoint
operation=library http=200
operation=library_page page=5 start_index=80 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=100 route_source=library_endpoint
operation=library http=200
operation=library_page page=6 start_index=100 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=120 route_source=library_endpoint
operation=library http=200
operation=library_page page=7 start_index=120 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=140 route_source=library_endpoint
operation=library http=200
operation=library_page page=8 start_index=140 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=160 route_source=library_endpoint
operation=library http=200
operation=library_page page=9 start_index=160 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=180 route_source=library_endpoint
operation=library http=200
operation=library_page page=10 start_index=180 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=200 route_source=library_endpoint
operation=library http=200
operation=library_page page=11 start_index=200 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=220 route_source=library_endpoint
operation=library http=200
operation=library_page page=12 start_index=220 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=240 route_source=library_endpoint
operation=library http=200
operation=library_page page=13 start_index=240 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=260 route_source=library_endpoint
operation=library http=200
operation=library_page page=14 start_index=260 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=280 route_source=library_endpoint
operation=library http=200
operation=library_page page=15 start_index=280 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=300 route_source=library_endpoint
operation=library http=200
operation=library_page page=16 start_index=300 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=320 route_source=library_endpoint
operation=library http=200
operation=library_page page=17 start_index=320 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=340 route_source=library_endpoint
operation=library http=200
operation=library_page page=18 start_index=340 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=360 route_source=library_endpoint
operation=library http=200
operation=library_page page=19 start_index=360 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=380 route_source=library_endpoint
operation=library http=200
operation=library_page page=20 start_index=380 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=400 route_source=library_endpoint
operation=library http=200
operation=library_page page=21 start_index=400 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=420 route_source=library_endpoint
operation=library http=200
operation=library_page page=22 start_index=420 result=page_received entries=20 source_nodes=20
operation=library_pagination state=next source=resource.paginationModel api_path_present=False pagination_type=widgets parameter_keys=['pageId', 'pageSize', 'pageType', 'serviceToken', 'startIndex', 'swiftId'] page_type=yvl next_start_index=440 route_source=library_endpoint
operation=library http=200
operation=library_page page=23 start_index=440 result=page_received entries=5 source_nodes=5
operation=library_pagination state=end source=resource.paginationModel
operation=library result=enumeration_finished stop_reason=no_next_pagination_model pages=23 titles=444 entries=444 unparsed_source_nodes=0
operation=library counts_by_content_type={"MOVIE": 372, "SEASON": 72}
operation=library result=saved path="~/Library/Application Support/PrimeTVPOC/library.json"
```
