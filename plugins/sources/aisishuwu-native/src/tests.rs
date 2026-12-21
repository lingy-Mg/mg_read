use super::*;
use std::collections::BTreeMap;
use std::sync::Mutex;

#[derive(Default)]
struct FixtureHost {
    cancelled: bool,
    incomplete_catalog: bool,
    long_content: bool,
    current_site: bool,
    reader_ticket_required: bool,
    cache: Mutex<BTreeMap<String, String>>,
    http_calls: Mutex<Vec<String>>,
}

impl SourceIo for FixtureHost {
    fn cancelled(&self) -> bool {
        self.cancelled
    }
    fn http<'a>(&'a self, request: &'a Value) -> HttpFuture<'a> {
        Box::pin(async move {
            let url = request["url"].as_str().unwrap_or_default().to_string();
            self.http_calls.lock().unwrap().push(url.clone());
            let parsed = url::Url::parse(&url).unwrap();
            if self.current_site {
                return current_fixture(&parsed, self.reader_ticket_required);
            }
            if parsed.path() == "/api/v1/categories" {
                return Err(NativeError::new("source_http_error", "Upstream HTTP 404"));
            }
            let body = if parsed.path().starts_with("/novel/") {
                detail_html(
                    parsed
                        .path()
                        .trim_start_matches("/novel/")
                        .trim_end_matches(".html"),
                )
            } else if parsed.path().starts_with("/other/chapters/") {
                catalog_html(
                    self.incomplete_catalog,
                    parsed.query().unwrap_or("").contains("page=2"),
                )
            } else if parsed.path().starts_with("/book/") && self.long_content {
                format!(
                    "<h1>长章节</h1><div class='read-content'><p>{}</p></div>",
                    "长内容".repeat(1_000_000)
                )
            } else if parsed.path().starts_with("/book/") {
                "<h1>测试章节</h1><div class='read-content'><p>第一段。</p><script>广告脚本</script><p>第二段。</p></div>".to_string()
            } else {
                list_html()
            };
            Ok(json!({"body":body,"status":200,"headers":{"content-type":"text/html"}}))
        })
    }
    fn read(&self, path: &str) -> Result<Option<String>, NativeError> {
        Ok(self.cache.lock().unwrap().get(path).cloned())
    }
    fn write(&self, path: &str, value: &str) -> Result<(), NativeError> {
        self.cache
            .lock()
            .unwrap()
            .insert(path.to_owned(), value.to_owned());
        Ok(())
    }
    fn remove(&self, path: &str) -> Result<(), NativeError> {
        self.cache.lock().unwrap().remove(path);
        Ok(())
    }
}

fn current_fixture(url: &url::Url, reader_ticket_required: bool) -> Result<Value, NativeError> {
    let book = json!({
        "id":42,"book_no":810042,"title":"星河旅记","category_id":25,"cover_url":"/api/v1/media/test-cover",
        "has_paid_chapters":false,"chapter_count":2,"view_count":100
    });
    let other = json!({"id":43,"book_no":810043,"title":"星河","category_id":25});
    let first_chapter =
        json!({"book_id":42,"chapter_no":920042,"display_title":"第一章","is_free":true});
    let page: u64 = url
        .query_pairs()
        .find(|(key, _)| key == "page")
        .and_then(|(_, value)| value.parse().ok())
        .unwrap_or(1);
    let data = match url.path() {
        "/api/v1/categories" => {
            json!([{"id":25,"name":"科幻","slug":"legacy-71","is_active":true}])
        }
        "/api/v1/books" => json!({
            "books":if page == 1 { vec![book, other] } else { vec![json!({"book_no":810044,"title":"星河后传"})] },
            "total":3,"page":page,"total_pages":2
        }),
        "/api/v1/search/books" => json!({"items":[other,book],"total":2,"page":1,"total_pages":1}),
        "/api/v1/books/by-no/810042" => json!({"id":42,"book_no":810042}),
        "/api/v1/books/42" => book,
        "/api/v1/books/42/chapters" => {
            json!([first_chapter,{"chapter_no":920043,"title":"第二章","is_free":false}])
        }
        "/api/v1/chapters/920042" if reader_ticket_required => {
            return Err(NativeError::new("source_http_error", "Upstream HTTP 403"));
        }
        "/api/v1/chapters/920042" => json!({
            "chapter":first_chapter,"can_read":true,"content":"<p>第一段</p><script>ignore()</script><p>第二段</p>"
        }),
        "/api/v1/chapters/920043" => json!({
            "chapter":{"book_id":43,"chapter_no":920043},"can_read":true,"content":"另一部作品"
        }),
        "/search" => return Ok(json!({"status":200,"body":"<main><h1>全部作品</h1></main>"})),
        _ => panic!("unexpected fixture request: {url}"),
    };
    Ok(json!({"status":200,"body":json!({"code":200,"data":data}).to_string()}))
}

#[test]
fn current_discovery_and_search_use_site_pagination_and_registered_covers() {
    let host = FixtureHost {
        current_site: true,
        ..Default::default()
    };
    let home = call(&host, "discover", json!({"pageSize":2}));
    assert_eq!(
        home["value"]["document"]["components"][2]["children"][0]["categories"][1]["target"],
        "library:latest"
    );
    let list = call(
        &host,
        "discover",
        json!({"target":"browse:71:word","pageSize":1}),
    );
    let components = &list["value"]["document"]["components"];
    assert_eq!(components[0]["groups"][0]["selectedOptionId"], "71");
    let collection = &components[1]["children"][0];
    assert_eq!(
        collection["items"][0]["content"]["coverUrl"]["$resource"]["kind"],
        "image"
    );
    let continuation = &collection["continuation"];
    let append = call(
        &host,
        "discover",
        json!({
            "target":continuation["target"],"cursor":continuation["cursor"],"collectionId":collection["id"],"pageSize":1
        }),
    );
    assert_eq!(
        append["value"]["items"][0]["content"]["id"],
        "novel:book:810043"
    );
    assert_eq!(append["value"]["continuation"]["cursor"], "alice-page:2:0");
    assert!(
        host.http_calls
            .lock()
            .unwrap()
            .iter()
            .any(|url| url.contains("sort_by=word_count") && url.contains("category_id=25"))
    );
    let search = call(&host, "search", json!({"query":"星河旅记","pageSize":1}));
    assert_eq!(search["value"]["items"][0]["id"], "novel:book:810042");
    let suggestions = call(&host, "searchSuggestions", json!({"pageSize":4}));
    assert_eq!(suggestions["value"]["items"], json!([]));
}

#[test]
fn current_catalog_and_reader_bind_public_chapters_to_their_books() {
    let host = FixtureHost {
        current_site: true,
        ..Default::default()
    };
    let id = "novel:book:810042";
    let detail = call(&host, "getDetail", json!({"id":id}));
    assert_eq!(
        detail["value"]["catalogUrl"],
        format!("{}/books/810042", parsing::ORIGIN)
    );
    let catalog = call(&host, "getChapters", json!({"id":id}));
    let chapters = catalog["value"]["items"].as_array().unwrap();
    assert_eq!(chapters.len(), 2);
    assert_eq!(chapters[0]["order"], 0);
    assert_eq!(chapters[1]["isLocked"], true);
    let readable = json!({"id":id,"chapterId":chapters[0]["id"]});
    let content = call(&host, "getContent", readable.clone());
    assert_eq!(content["value"]["text"], "第一段\n\n第二段");
    let foreign = call(
        &host,
        "getContent",
        json!({"id":id,"chapterId":chapters[1]["id"]}),
    );
    assert_eq!(foreign["error"]["code"], "response_invalid");
    let protected_host = FixtureHost {
        current_site: true,
        reader_ticket_required: true,
        ..Default::default()
    };
    let denied = call(&protected_host, "getContent", readable);
    assert_eq!(denied["error"]["code"], "source_access_blocked");
    assert!(
        denied["error"]["message"]
            .as_str()
            .unwrap()
            .ends_with("/read/920042")
    );
}
fn host_api(host: &FixtureHost) -> &FixtureHost {
    host
}
fn call(host: &FixtureHost, method: &str, request: Value) -> Value {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
        .block_on(invoke_inner(
            host,
            json!({"method":method,"request":request}),
        ))
        .unwrap_or_else(failure)
}

fn detail_html(id: &str) -> String {
    format!("<h1 class='novel_title'>测试图书{id}</h1><div class='pic'><img src='https://img.321cdn.com/cover.jpg'></div>
      <div class='novel_info'><p>作者：<a href='/search.html?f=author'>测试作者</a></p><p>字数：1.2万 章节：3</p>
      <p>状态：连载</p><p>热度：3万 收藏：20</p><a href='/lists/71.html'>科幻</a></div><div class='jianjie'><p>测试简介</p></div>")
}

fn list_html() -> String {
    let categories = (1..=50)
        .map(|n| format!("<a href='/lists/{n}.html'>分类{n}</a>"))
        .collect::<String>();
    format!("<div class='innerss'><div class='title'>热门推荐小说</div><div class='details'><ul class='item-list'><li><a class='titles'>推荐一</a></li><li><a class='titles'>推荐二</a></li></ul></div></div>{categories}<div class='list-group-item'><a href='/novel/1.html'>测试图书1</a></div>
      <div class='list-group-item'><a href='/novel/2.html'>测试图书2</a></div><a rel='next' href='?page=2'>下一页</a>")
}

fn catalog_html(incomplete: bool, second: bool) -> String {
    if incomplete {
        return "<div class='book_newchap'><div class='tit'>全3章</div></div><div class='mulu_list'><a href='/book/1/1.html'>第一章</a></div>".to_string();
    }
    let ids: &[usize] = if second { &[2, 3] } else { &[1, 2] };
    let chapters = ids
        .iter()
        .map(|n| format!("<a href='/book/1/{n}.html'>第{n}章</a>"))
        .collect::<String>();
    let next = if second {
        ""
    } else {
        "<a rel='next' href='?page=2'>下一页</a>"
    };
    format!(
        "<div class='book_newchap'><div class='tit'>全3章</div></div><div class='mulu_list'>{chapters}</div>{next}"
    )
}

#[test]
fn projects_fixture_capabilities_without_node() {
    let fixture = FixtureHost::default();
    let host = host_api(&fixture);

    let detail = call(&host, "getDetail", json!({"id":"novel:1"}));
    assert_eq!(detail["ok"], true);
    assert_eq!(detail["value"]["wordCount"], 12000);
    assert_eq!(detail["value"]["chapterCount"], 3);
    assert_eq!(
        detail["value"]["coverUrl"]["$resource"]["url"],
        "https://img.321cdn.com/cover.jpg"
    );
    assert_eq!(
        fixture
            .http_calls
            .lock()
            .unwrap()
            .last()
            .map(String::as_str),
        Some("https://www.alicesw.com/novel/1.html")
    );

    let search = call(
        &host,
        "search",
        json!({"query":"测试","cursor":null,"pageSize":2}),
    );
    assert_eq!(search["value"]["items"].as_array().unwrap().len(), 2);
    assert_eq!(search["value"]["nextCursor"], "search-page:2");

    let home = call(
        &host,
        "discover",
        json!({"target":null,"cursor":null,"collectionId":null,"pageSize":2}),
    );
    assert_eq!(home["value"]["kind"], "document");
    let suggestions = call(
        &host,
        "searchSuggestions",
        json!({"cursor":null,"pageSize":2}),
    );
    assert_eq!(suggestions["value"]["items"][0]["query"], "推荐一");
    let chapters = call(&host, "getChapters", json!({"id":"novel:1"}));
    assert_eq!(chapters["value"]["items"].as_array().unwrap().len(), 3);
    assert_eq!(chapters["value"]["items"][0]["order"], 0);
    let content = call(
        &host,
        "getContent",
        json!({"id":"novel:1","chapterId":crate::parsing::chapter_id(&url::Url::parse("https://www.alicesw.com/book/1/1.html").unwrap()).unwrap()}),
    );
    assert_eq!(content["value"]["text"], "第一段。\n\n第二段。");
}

#[test]
fn cache_persists_the_full_result_and_does_not_cache_host_proxy_urls() {
    let fixture = FixtureHost::default();
    let host = host_api(&fixture);
    let request = json!({"id":"novel:7"});
    let first = call(&host, "getDetail", request.clone());
    let fetches = fixture.http_calls.lock().unwrap().len();
    assert!(fixture.cache.lock().unwrap().len() == 1);
    let cache = fixture.cache.lock().unwrap();
    let cached_text = cache.values().next().unwrap();
    assert!(cached_text.contains("$resource"));
    assert!(!cached_text.contains("127.0.0.1"));
    drop(cache);
    let second = call(&host, "getDetail", request);
    assert_eq!(first, second);
    assert_eq!(fixture.http_calls.lock().unwrap().len(), fetches);
}

#[test]
fn cancellation_stops_before_network_io() {
    let fixture = FixtureHost {
        cancelled: true,
        ..FixtureHost::default()
    };
    let host = host_api(&fixture);
    let cancelled = call(&host, "getDetail", json!({"id":"novel:1"}));
    assert_eq!(cancelled["error"]["code"], "cancelled");
    assert!(fixture.http_calls.lock().unwrap().is_empty());
}

#[test]
fn incomplete_catalog_fails_and_long_chapter_text_is_not_truncated() {
    let incomplete = FixtureHost {
        incomplete_catalog: true,
        ..FixtureHost::default()
    };
    let incomplete_host = host_api(&incomplete);
    let result = call(&incomplete_host, "getChapters", json!({"id":"novel:1"}));
    assert_eq!(result["error"]["code"], "catalog_incomplete");

    let long = FixtureHost {
        long_content: true,
        ..FixtureHost::default()
    };
    let long_host = host_api(&long);
    let chapter_id = crate::parsing::chapter_id(
        &url::Url::parse("https://www.alicesw.com/book/1/5.html").unwrap(),
    )
    .unwrap();
    let result = call(
        &long_host,
        "getContent",
        json!({"id":"novel:1","chapterId":chapter_id.clone()}),
    );
    let text = result["value"]["text"].as_str().unwrap();
    assert_eq!(
        text.chars().filter(|character| *character == '长').count(),
        1_000_000
    );
    let fetches = long.http_calls.lock().unwrap().len();
    assert!(
        long.cache
            .lock()
            .unwrap()
            .values()
            .any(|value| value.len() > 8 * 1024 * 1024)
    );
    let cached = call(
        &long_host,
        "getContent",
        json!({"id":"novel:1","chapterId":chapter_id}),
    );
    assert_eq!(cached, result);
    assert_eq!(long.http_calls.lock().unwrap().len(), fetches);
}

#[test]
fn invalid_source_identity_is_rejected_before_http() {
    let fixture = FixtureHost::default();
    let host = host_api(&fixture);
    let result = call(&host, "getDetail", json!({"id":"novel:../other"}));
    assert_eq!(result["error"]["code"], "id_invalid");
    assert!(fixture.http_calls.lock().unwrap().is_empty());
}
