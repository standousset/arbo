# Arbo

Arbo is a small Mac app that shows your files as a tree, with their sizes and numbers of files. Type a part of a name to find a file or a folder.

![The file tree with the number of files and the size of each folder](docs/tree.png)

## What it does

- Finds files and folders by name while you type.
- Shows the size and the number of files of each folder.
- Filters by type, size, number of files, hidden files and empty folders.
- Focuses on one folder.
- Shows an item in Finder, or copies its path.

![The results of a search for "report"](docs/search.png)

## What it reads

Arbo reads file names and sizes. It does not open your files.

When it starts, at most one time each day, Arbo asks GitHub for the number of the latest version. It sends no data about your files, but GitHub sees your IP address. If a newer version exists, an "Update available" button appears at the bottom of the window. You download it yourself.

At the first start, you select the folders that Arbo reads. You can read the others later.

![The first page, where you select what Arbo reads](docs/start.png)

Arbo saves its index, which contains file names, in `~/Library/Caches/io.github.standousset.arbo/`. It does not list the names inside `node_modules` and `.git` folders.

## Install

There is no download yet. Build the app from the source code. You need macOS 13 or later and the Xcode command line tools.

```bash
./build.sh
```

The app is then in `build/Arbo.app`.

## Keys

| Key | Action |
|---|---|
| ↑ ↓ | Move |
| ← → | Close or open a folder |
| Double-click | Focus on a folder |
| Esc | Leave the focus, then clear the search |
| Return | Read the folder, or show the item in Finder |
| ⌘C | Copy the path |

## Tests

```bash
./build.sh
```

```bash
build/Arbo.app/Contents/MacOS/Arbo --selftest
```

## License

[MIT](LICENSE)
