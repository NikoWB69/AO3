import re
import requests
from bs4 import BeautifulSoup
from fastapi import FastAPI, HTTPException, Query
import uvicorn

app = FastAPI(title="AO3 Bridge API")

# AO3 requires a custom User-Agent to avoid generic request blocking
HEADERS = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) CC-Reader-Bridge/1.0"
}

@app.get("/search")
def search(q: str = Query(...)):
    url = f"https://archiveofourown.org/works/search?work_search[query]={requests.utils.quote(q)}"
    
    try:
        response = requests.get(url, headers=HEADERS, timeout=10)
        response.raise_for_status()
    except requests.RequestException as e:
        raise HTTPException(status_code=502, detail=f"Failed to reach AO3: {str(e)}")

    soup = BeautifulSoup(response.text, "html.parser")
    results = []

    for blurb in soup.find_all("li", class_=re.compile(r"\bwork\b")):
        # Extract Work ID
        work_id = blurb.get("id", "").replace("work_", "")
        if not work_id:
            continue

        # Extract Title & Author
        heading = blurb.find("h4", class_="heading")
        title = heading.find("a").get_text(strip=True) if heading and heading.find("a") else "Untitled"
        author_links = heading.find_all("a", rel="author") if heading else []
        author = ", ".join([a.get_text(strip=True) for a in author_links]) or "Anonymous"

        results.append({
            "id": str(work_id),
            "title": title,
            "author": author,
        })

    # Limit to the first 30 results to prevent ComputerCraft payload errors on massive searches
    return {"results": results[:30]}


@app.get("/work/{work_id}")
def get_full_text(work_id: str):
    # Appending view_full_work=true pulls all chapters onto one page
    url = f"https://archiveofourown.org/works/{work_id}?view_full_work=true"
    
    try:
        response = requests.get(url, headers=HEADERS, timeout=15)
        response.raise_for_status()
    except requests.RequestException as e:
        raise HTTPException(status_code=502, detail=f"Failed to fetch work {work_id}: {str(e)}")

    soup = BeautifulSoup(response.text, "html.parser")

    # Locate content containers
    userstory_divs = soup.find_all("div", class_="userstuff")
    if not userstory_divs:
        raise HTTPException(status_code=404, detail="Work content not found or is restricted.")

    text_parts = []
    for div in userstory_divs:
        paragraphs = div.find_all(["p", "br", "h1", "h2", "h3", "blockquote"])
        if paragraphs:
            for elem in paragraphs:
                p_text = elem.get_text().strip()
                if p_text:
                    text_parts.append(p_text)
        else:
            text_parts.append(div.get_text().strip())

    full_text = "\n\n".join(text_parts)

    return {
        "id": work_id,
        "text": full_text
    }

if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8000)
