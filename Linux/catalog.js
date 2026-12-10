const catalog = JSON.parse(document.getElementById('bundled-catalog').textContent);
const books = document.getElementById('books');
const chapters = document.getElementById('chapters');
for (const title of Object.keys(catalog)) books.add(new Option(title, title));
function showChapters() {
  chapters.replaceChildren();
  for (const chapter of catalog[books.value]) {
    const details = document.createElement('details');
    const title = document.createElement('summary');
    title.textContent = chapter.title;
    details.append(title);
    for (const section of chapter.sections || []) {
      const item = document.createElement('div');
      item.textContent = section;
      details.append(item);
    }
    chapters.append(details);
  }
}
books.onchange = showChapters;
showChapters();
