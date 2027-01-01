# shelflist

`shelflist` prints a list of books in the order of their shelf marks. It is a practice task, and is in no set.

```
shelflist FILE
```

## Input

The file has one book on each line: a mark, a semicolon, and a title. A line ends with a line feed, which the last one may lack. A carriage
return just before the line feed, or at the very end of the file, is no part of the line. A line with no bytes left is skipped, but it counts
in the numbering, which starts at 1.

The mark is everything before the first semicolon. It has one or more bytes, each a letter `A` to `Z` or a digit. The title is
everything after that semicolon, any bytes, also none.

## Order

A mark is read as pieces: each longest run of digits is one number, and each letter is a piece of its own. Two marks are compared piece by
piece from the left. At the first place where they differ:

1. a number comes before a letter;
2. of two numbers the smaller comes first, by value. A number may have any count of digits, also more than fit in 64 bits;
3. of two letters the one with the smaller byte comes first.

If one mark has no pieces left where the other has some, it comes first. Marks with the same pieces, such as `A7` and `A007`, are one
**shelf**. The books of a shelf stay in the order of the file.

## Output

For each shelf, in order, one line: the mark as the shelf's first book in the file writes it, a colon, a space, and the titles of its books,
joined by ` / ` (space, slash, space). Then one last line: the count of books, a space, `books on`, a space, the count of shelves, a space, `shelves`.
The words do not change for a count of 1. Exit status 0.

## Errors

A line is wrong if it has no semicolon, or if its mark is empty or has another byte. For each wrong line, in the order of the file, a
line goes to standard error: `line N: no semicolon` or `line N: bad mark`. If any line is wrong, nothing goes to standard output, and the exit status is 1.

If there is not exactly one argument, `usage: shelflist FILE` and a line feed go to standard error, and the status is 2. If the file cannot be
read, `cannot read: ` with the name as given and a line feed go to standard error, and the status is 1.
