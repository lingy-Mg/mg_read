//! Visitor API routes and projection for the current Alice website.
use crate::parsing::{ORIGIN, Result, selector, txt};
use crate::source::{result, size, string};
use scraper::Html;
use serde_json::{Value, json};
use std::collections::HashSet;
use url::Url;

const SITE_PAGE_SIZE: usize = 30;
const RANKINGS: [(&str, &str, &str); 4] = [
    ("hot", "热度榜", "hot"),
    ("views", "阅读榜", "view_count"),
    ("favorites", "收藏榜", "favorite_count"),
    ("words", "字数榜", "word_count"),
];
const ORDERS: [(&str, &str, &str); 4] = [
    ("default", "默认", "updated_at"),
    ("update_time", "按更新", "updated_at"),
    ("word", "按字数", "word_count"),
    ("hits", "按人气", "view_count"),
];

#[derive(Clone)]
struct Category {
    id: String,
    name: String,
    site_id: u64,
}

fn api(path: &str) -> Url {
    Url::parse(&format!("{ORIGIN}/api/v1{path}")).unwrap()
}

fn request(url: Url) -> Value {
    json!({"url":url.as_str(),"headers":{"Accept":"application/json"}})
}

fn fetch(requests: Vec<Value>, state: Value) -> Value {
    json!({"kind":"http","requests":requests,"state":state})
}

fn get(path: &str, state: Value) -> Value {
    fetch(vec![request(api(path))], state)
}

fn decode(response: &Value) -> Result<Value> {
    let body = response["body"].as_str().ok_or("response_invalid")?;
    let envelope: Value = serde_json::from_str(body).map_err(|_| "response_invalid")?;
    if !matches!(envelope["code"].as_u64(), Some(0 | 200)) {
        return Err("response_invalid");
    }
    envelope.get("data").cloned().ok_or("response_invalid")
}

fn positive(value: &Value) -> Option<u64> {
    value.as_u64().filter(|id| *id > 0)
}

fn text(value: &Value) -> Option<&str> {
    value.as_str().map(str::trim).filter(|s| !s.is_empty())
}

fn identifier(value: &str) -> Option<u64> {
    (!value.is_empty() && value.bytes().all(|byte| byte.is_ascii_digit()))
        .then(|| value.parse::<u64>().ok().filter(|id| *id > 0))
        .flatten()
}

fn id(value: &str, prefix: &str) -> Option<u64> {
    value.strip_prefix(prefix).and_then(identifier)
}

fn categories(rows: &Value) -> Result<Vec<Category>> {
    Ok(rows
        .as_array()
        .ok_or("response_invalid")?
        .iter()
        .filter_map(|row| {
            let site_id = positive(&row["id"])?;
            let name = text(&row["name"])?;
            if row["is_active"] == false {
                return None;
            }
            let id = row["slug"]
                .as_str()
                .and_then(|slug| id(slug, "legacy-"))
                .map_or_else(|| format!("v2-{site_id}"), |old| old.to_string());
            Some(Category {
                id,
                name: name.into(),
                site_id,
            })
        })
        .collect())
}

fn cover(row: &Value) -> Option<Value> {
    let base = Url::parse(ORIGIN).ok()?;
    let url = base.join(text(&row["cover_url"])?).ok()?;
    if ![ORIGIN, "https://img.321cdn.com"].contains(&url.origin().ascii_serialization().as_str())
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return None;
    }
    Some(json!({"$resource":{"kind":"image","url":url.as_str(),"headers":{"Accept":"image/*"}}}))
}

fn summary(row: &Value, categories: &[Category]) -> Result<Value> {
    let book_no = positive(&row["book_no"]).ok_or("response_invalid")?;
    let title = text(&row["title"]).ok_or("response_invalid")?;
    let category = text(&row["category"]["name"]).or_else(|| {
        let site_id = positive(&row["category_id"])?;
        categories
            .iter()
            .find(|category| category.site_id == site_id)
            .map(|category| category.name.as_str())
    });
    let mut tags = HashSet::new();
    let tags: Vec<_> = row["tags"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|tag| text(&tag["name"]).or_else(|| text(tag)))
        .filter(|tag| tags.insert(*tag))
        .collect();
    let access = if row["has_paid_chapters"] == true {
        match row["free_chapter_count"].as_u64() {
            Some(0) => "paid",
            Some(_) => "mixed",
            None => "unknown",
        }
    } else if row["is_vip_exclusive"] == true {
        "paid"
    } else if row["is_free"] == true || row["has_paid_chapters"] == false {
        "free"
    } else {
        "unknown"
    };
    let mut attributes = Vec::new();
    for (field, key, label) in [
        ("view_count", "heat", "阅读"),
        ("favorite_count", "favorites", "收藏"),
    ] {
        if let Some(count) = row[field].as_u64() {
            attributes.push(json!({"key":key,"label":label,"value":count.to_string()}));
        }
    }
    Ok(json!({
        "id":format!("novel:book:{book_no}"), "title":title, "contentKind":"novel", "coverOrientation":"portrait",
        "author":text(&row["original_author"]).or_else(|| text(&row["author_name"])).or_else(|| text(&row["author"]["pen_name"])),
        "url":format!("{ORIGIN}/books/{book_no}"), "coverUrl":cover(row),
        "description":text(&row["synopsis"]).or_else(|| text(&row["content"]["synopsis"])), "language":null,
        "status":match row["is_finished"].as_bool() { Some(true) => "completed", Some(false) => "ongoing", None => "unknown" },
        "access":access, "wordCount":row["word_count"].as_u64(), "chapterCount":row["chapter_count"].as_u64(),
        "publishedAt":null, "updatedAt":text(&row["last_chapter_at"]).or_else(|| text(&row["updated_at"])),
        "latestChapter":null, "categories":category.into_iter().collect::<Vec<_>>(), "tags":tags, "attributes":attributes
    }))
}

fn list(data: &Value, key: &str, categories: &[Category]) -> Result<Vec<Value>> {
    let mut seen = HashSet::new();
    let mut items = Vec::new();
    for row in data[key].as_array().ok_or("response_invalid")? {
        let item = summary(row, categories)?;
        if seen.insert(positive(&row["book_no"])) {
            items.push(item);
        }
    }
    Ok(items)
}

fn window(cursor: &Value) -> Result<(u64, usize)> {
    if cursor.is_null() {
        return Ok((1, 0));
    }
    let (page, offset) = cursor
        .as_str()
        .and_then(|cursor| cursor.strip_prefix("alice-page:"))
        .and_then(|cursor| cursor.split_once(':'))
        .ok_or("cursor_invalid")?;
    Ok((
        identifier(page).ok_or("cursor_invalid")?,
        offset
            .parse::<usize>()
            .ok()
            .filter(|offset| *offset < SITE_PAGE_SIZE)
            .ok_or("cursor_invalid")?,
    ))
}

fn books_request(route: &str, page: u64, query: &[(&str, &str)]) -> Value {
    let mut url = api(route);
    url.query_pairs_mut()
        .extend_pairs(query.iter().copied())
        .append_pair("page", &page.to_string())
        .append_pair("page_size", &SITE_PAGE_SIZE.to_string());
    request(url)
}

fn document(components: Vec<Value>) -> Value {
    result(json!({"kind":"document","document":{"components":components}}))
}

fn discovery_items(items: impl IntoIterator<Item = Value>) -> Vec<Value> {
    items
        .into_iter()
        .map(|content| json!({"content":content,"rank":null,"metric":null,"recommendation":null}))
        .collect()
}

fn section(id: &str, title: &str, children: Vec<Value>) -> Value {
    json!({"type":"section","id":id,"title":title,"subtitle":null,"icon":null,"children":children})
}

fn links(id: &str, entries: Vec<Value>) -> Value {
    json!({"type":"categoryCollection","id":id,"layout":"chips","categories":entries})
}

fn link(id: &str, title: &str, target: &str) -> Value {
    json!({"id":id,"title":title,"target":target,"count":null,"url":null,"icon":null})
}

fn collection(id: &str, layout: &str, items: Vec<Value>, continuation: Value) -> Value {
    json!({"type":"contentCollection","id":id,"layout":layout,"items":items,"continuation":continuation})
}

fn home(responses: &Value, categories: &[Category], size: usize) -> Result<Value> {
    let mut components = vec![
        section(
            "source-categories-section",
            "按题材找书",
            vec![links(
                "source-categories",
                categories
                    .iter()
                    .map(|category| {
                        let target = format!("category:{}", category.id);
                        link(&target, &category.name, &target)
                    })
                    .collect(),
            )],
        ),
        section(
            "source-rankings-section",
            "热门榜单",
            vec![links(
                "source-rankings",
                RANKINGS
                    .iter()
                    .map(|(id, title, _)| link(id, title, &format!("ranking:{id}")))
                    .collect(),
            )],
        ),
        section(
            "source-library-section",
            "小说书库",
            vec![links(
                "source-library",
                vec![
                    link("original", "原创专区", "library:original"),
                    link("latest", "最新小说", "library:latest"),
                ],
            )],
        ),
    ];
    for (index, (id, title, layout)) in [
        ("source-original", "原创专区", "coverGrid"),
        ("source-popular", "热门推荐小说", "compact"),
        ("source-latest", "最新小说", "list"),
    ]
    .iter()
    .enumerate()
    {
        let items = list(&decode(&responses[index])?, "books", categories)?;
        if !items.is_empty() {
            components.push(section(
                &format!("{id}-section"),
                title,
                vec![collection(
                    &format!("{id}-books"),
                    layout,
                    discovery_items(items.into_iter().take(size.min(12))),
                    Value::Null,
                )],
            ));
        }
    }
    Ok(document(components))
}

fn browse_target(category: &str, order: &str) -> String {
    match (category, order) {
        ("all", "default") => "library:latest".into(),
        (category, "default") => format!("category:{category}"),
        (category, order) => format!("browse:{category}:{order}"),
    }
}

fn browse_filters(categories: &[Category], category: &str, order: &str) -> Value {
    let option = |id: &str, label: &str, target: String| json!({"id":id,"label":label,"target":target,"icon":null});
    let mut categories_options = vec![option("all", "全部", browse_target("all", order))];
    categories_options.extend(
        categories
            .iter()
            .map(|entry| option(&entry.id, &entry.name, browse_target(&entry.id, order))),
    );
    let orders: Vec<_> = ORDERS
        .iter()
        .map(|(id, label, _)| option(id, label, browse_target(category, id)))
        .collect();
    json!({"type":"filters","id":"source-browse-filters","resetTarget":"library:latest","groups":[
        {"id":"category","label":"分类","selectedOptionId":category,"options":categories_options},
        {"id":"order","label":"排序","selectedOptionId":order,"options":orders}
    ]})
}

fn discover_list(
    args: &Value,
    raw_categories: Value,
    categories: &[Category],
    target: &str,
) -> Result<Value> {
    let original = target == "library:original";
    let ranking = target
        .strip_prefix("ranking:")
        .and_then(|id| RANKINGS.iter().find(|entry| entry.0 == id));
    let (category_id, order) = if let Some(category) = target.strip_prefix("category:") {
        (category, "default")
    } else if let Some(browse) = target.strip_prefix("browse:") {
        browse.split_once(':').ok_or("target_invalid")?
    } else if target == "library:latest" || original || ranking.is_some() {
        ("all", "default")
    } else {
        return Err("target_invalid");
    };
    let category = categories.iter().find(|entry| entry.id == category_id);
    if category_id != "all" && category.is_none() {
        return Err("target_invalid");
    }
    let (_, _, sort) = ORDERS
        .iter()
        .find(|entry| entry.0 == order)
        .ok_or("target_invalid")?;
    let sort = ranking
        .map(|entry| entry.2)
        .unwrap_or(if original { "created_at" } else { sort });
    let collection_id = format!("{target}:books");
    let (page, _) = window(&args["cursor"])?;
    if !args["collectionId"].is_null()
        && (args["collectionId"] != collection_id || args["cursor"].is_null())
    {
        return Err("discovery_invalid");
    }
    let site_category = category.map(|category| category.site_id.to_string());
    let mut query = vec![("sort_by", sort), ("sort_order", "desc")];
    if let Some(site_id) = site_category.as_deref() {
        query.push(("category_id", site_id));
    }
    if original {
        query.push(("original", "1"));
    }
    let title = ranking
        .map(|entry| entry.1)
        .or_else(|| category.map(|entry| entry.name.as_str()))
        .unwrap_or(if original {
            "原创专区"
        } else {
            "最新小说"
        });
    let filters =
        (!original && ranking.is_none()).then(|| browse_filters(categories, category_id, order));
    Ok(fetch(
        vec![books_request("/books", page, &query)],
        json!({
            "stage":"current-list","categories":raw_categories,"title":title,"collectionId":collection_id,"filters":filters
        }),
    ))
}

fn list_response(input: &Value, categories: &[Category]) -> Result<Value> {
    let args = &input["request"];
    let state = &input["state"];
    let search = input["method"] == "search";
    let (page, offset) = window(&args["cursor"])?;
    let data = decode(&input["responses"][0])?;
    if data["page"] != page {
        return Err("response_invalid");
    }
    let total = data["total"].as_u64().ok_or("response_invalid")?;
    let pages = data["total_pages"].as_u64().ok_or("response_invalid")?;
    let mut items = list(&data, if search { "items" } else { "books" }, categories)?;
    if search && page == 1 {
        let query = string(args, "query")?.trim();
        items.sort_by_key(|item| item["title"] != query);
    }
    if offset > items.len() {
        return Err("cursor_invalid");
    }
    let end = items.len().min(offset + size(args)?);
    let cursor = if end < items.len() {
        Some(format!("alice-page:{page}:{end}"))
    } else if page < pages {
        Some(format!("alice-page:{}:0", page + 1))
    } else {
        None
    };
    let items: Vec<_> = items.drain(offset..end).collect();
    if search {
        return Ok(result(
            json!({"items":items,"nextCursor":cursor,"totalCount":total}),
        ));
    }
    let collection_id = string(state, "collectionId")?;
    let target = string(args, "target")?;
    let continuation = cursor.map(|cursor| json!({"target":target,"cursor":cursor}));
    let items = discovery_items(items);
    if !args["collectionId"].is_null() {
        return Ok(result(
            json!({"kind":"append","collectionId":collection_id,"items":items,"continuation":continuation}),
        ));
    }
    let mut components = Vec::new();
    if !state["filters"].is_null() {
        components.push(state["filters"].clone());
    }
    components.push(section(
        &format!("{collection_id}:section"),
        string(state, "title")?,
        vec![collection(
            collection_id,
            "list",
            items,
            json!(continuation),
        )],
    ));
    Ok(document(components))
}

fn catalog(data: &Value) -> Result<Value> {
    let rows = data.as_array().ok_or("response_invalid")?;
    if rows.len() > mgread_native_sdk::limits::CATALOG_ITEMS {
        return Err("catalog_limit");
    }
    let mut seen = HashSet::new();
    let mut items = Vec::with_capacity(rows.len());
    for (order, row) in rows.iter().enumerate() {
        let chapter = positive(&row["chapter_no"])
            .filter(|id| seen.insert(*id))
            .ok_or("response_invalid")?;
        let title = text(&row["display_title"])
            .or_else(|| text(&row["title"]))
            .ok_or("response_invalid")?;
        let locked = if row["is_unlocked"] == true {
            Some(false)
        } else {
            row["is_free"].as_bool().map(|free| !free)
        };
        items.push(json!({
            "id":format!("chapter:read:{chapter}"),"title":title,"order":order,"url":format!("{ORIGIN}/read/{chapter}"),
            "volumeTitle":text(&row["volume"]["title"]),"wordCount":row["word_count"].as_u64(),
            "updatedAt":text(&row["published_at"]),"isLocked":locked,"attributes":[]
        }));
    }
    Ok(result(json!({"items":items})))
}

fn content(data: &Value, site_id: u64, chapter: u64, chapter_id: &str) -> Result<Value> {
    let info = &data["chapter"];
    if info["book_id"] != site_id || info["chapter_no"] != chapter {
        return Err("response_invalid");
    }
    if data["can_read"] != true {
        return Err("source_access_blocked");
    }
    let body = text(&data["content"]).ok_or("chapter_empty")?;
    let body = if body.starts_with('<') {
        crate::parsing::html_text(body)
    } else {
        body.to_owned()
    };
    if body.trim().is_empty() {
        return Err("chapter_empty");
    }
    Ok(result(json!({
        "chapterId":chapter_id,"contentKind":"novel","text":body,"pages":[],
        "title":text(&info["display_title"]).or_else(|| text(&info["title"])),
        "updatedAt":text(&info["updated_at"]).or_else(|| text(&info["published_at"]))
    })))
}

fn suggestions(response: &Value, size: usize) -> Result<Value> {
    let html = response["body"].as_str().ok_or("response_invalid")?;
    let dom = Html::parse_document(html);
    let label = selector(".filter-label");
    let option = selector("button.filter-option");
    let mut seen = HashSet::new();
    let items: Vec<_> = dom
        .select(&selector(".filter-line"))
        .filter(|group| {
            group
                .select(&label)
                .any(|element| txt(element) == "热门搜索")
        })
        .flat_map(|group| group.select(&option))
        .map(txt)
        .filter(|query| !query.is_empty() && seen.insert(query.clone()))
        .take(size)
        .map(|query| json!({"query":query,"metric":null}))
        .collect();
    Ok(result(json!({"items":items,"nextCursor":null})))
}

pub fn handles(input: &Value) -> bool {
    if !input["state"].is_null() {
        return input["state"]["stage"]
            .as_str()
            .is_some_and(|stage| stage.starts_with("current-"));
    }
    matches!(
        input["method"].as_str(),
        Some("discover" | "search" | "searchSuggestions")
    ) || input["request"]["id"]
        .as_str()
        .is_some_and(|id| id.starts_with("novel:book:"))
}

pub fn dispatch(input: &Value) -> Result<Value> {
    let method = string(input, "method")?;
    let args = &input["request"];
    let state = &input["state"];
    let response = &input["responses"][0];
    match state["stage"].as_str() {
        Some("current-categories") => {
            if response["status"] == 404 {
                return crate::source::dispatch(input_without_state(input));
            }
            let raw = decode(response)?;
            let categories = categories(&raw)?;
            match method {
                "search" => {
                    let query = string(args, "query")?.trim();
                    let (page, _) = window(&args["cursor"])?;
                    Ok(fetch(
                        vec![books_request(
                            "/search/books",
                            page,
                            &[("q", query), ("sort", "relevance")],
                        )],
                        json!({"stage":"current-list","categories":raw}),
                    ))
                }
                "searchSuggestions" => {
                    if !args["cursor"].is_null() {
                        return Ok(result(json!({"items":[],"nextCursor":null})));
                    }
                    Ok(fetch(
                        vec![
                            json!({"url":format!("{ORIGIN}/search?sort=latest"),"headers":{"Accept":"text/html"}}),
                        ],
                        json!({"stage":"current-suggestions"}),
                    ))
                }
                "discover" => {
                    if let Some(target) = args["target"].as_str() {
                        return discover_list(args, raw, &categories, target);
                    }
                    if !args["target"].is_null()
                        || !args["cursor"].is_null()
                        || !args["collectionId"].is_null()
                    {
                        return Err("discovery_invalid");
                    }
                    Ok(fetch(
                        vec![
                            books_request(
                                "/books",
                                1,
                                &[
                                    ("original", "1"),
                                    ("sort_by", "created_at"),
                                    ("sort_order", "desc"),
                                ],
                            ),
                            books_request(
                                "/books",
                                1,
                                &[("sort_by", "hot"), ("sort_order", "desc")],
                            ),
                            books_request(
                                "/books",
                                1,
                                &[("sort_by", "updated_at"), ("sort_order", "desc")],
                            ),
                        ],
                        json!({"stage":"current-home","categories":raw}),
                    ))
                }
                _ => Err("method_unsupported"),
            }
        }
        Some("current-home") => home(
            &input["responses"],
            &categories(&state["categories"])?,
            size(args)?,
        ),
        Some("current-list") => list_response(input, &categories(&state["categories"])?),
        Some("current-suggestions") => suggestions(response, size(args)?),
        Some("current-identity") => {
            let book = decode(response)?;
            let site_id = positive(&book["id"]).ok_or("response_invalid")?;
            let book_no = positive(&book["book_no"])
                .filter(|id| state["bookNo"] == *id)
                .ok_or("response_invalid")?;
            match method {
                "getDetail" => Ok(get(
                    &format!("/books/{site_id}"),
                    json!({"stage":"current-detail","siteId":site_id,"bookNo":book_no}),
                )),
                "getChapters" => Ok(get(
                    &format!("/books/{site_id}/chapters"),
                    json!({"stage":"current-catalog"}),
                )),
                "getContent" => {
                    let chapter = positive(&state["chapter"]).ok_or("chapter_invalid")?;
                    let mut get_content = request(api(&format!("/chapters/{chapter}")));
                    get_content["readerUrl"] = json!(format!("{ORIGIN}/read/{chapter}"));
                    Ok(fetch(
                        vec![get_content],
                        json!({"stage":"current-content","siteId":site_id,"chapter":chapter}),
                    ))
                }
                _ => Err("method_unsupported"),
            }
        }
        Some("current-detail") => {
            let book = decode(response)?;
            if book["id"] != state["siteId"] || book["book_no"] != state["bookNo"] {
                return Err("response_invalid");
            }
            let mut detail = summary(&book, &[])?;
            detail["aliases"] = json!([]);
            detail["catalogUrl"] = detail["url"].clone();
            Ok(result(detail))
        }
        Some("current-catalog") => catalog(&decode(response)?),
        Some("current-content") => content(
            &decode(response)?,
            positive(&state["siteId"]).ok_or("response_invalid")?,
            positive(&state["chapter"]).ok_or("response_invalid")?,
            string(args, "chapterId")?,
        ),
        None if state.is_null() => {
            if matches!(method, "discover" | "search" | "searchSuggestions") {
                size(args)?;
                let mut category_request = request(api("/categories"));
                category_request["allowNotFound"] = json!(true);
                return Ok(fetch(
                    vec![category_request],
                    json!({"stage":"current-categories"}),
                ));
            }
            let book_no = id(string(args, "id")?, "novel:book:").ok_or("id_invalid")?;
            let chapter = if method == "getContent" {
                Some(id(string(args, "chapterId")?, "chapter:read:").ok_or("chapter_invalid")?)
            } else {
                None
            };
            Ok(get(
                &format!("/books/by-no/{book_no}"),
                json!({"stage":"current-identity","bookNo":book_no,"chapter":chapter}),
            ))
        }
        _ => Err("response_invalid"),
    }
}

fn input_without_state(input: &Value) -> Value {
    json!({"method":input["method"],"request":input["request"],"state":null})
}
