import 'dart:convert';
import 'package:unorm_dart/unorm_dart.dart' as unicode;
import 'models.dart';

// Hangul NFC syllables have Korean dictionary order. Numeric runs compare by
// value without integer overflow; equivalent normalized names remain stable.
int compareKoreanNatural(String a,String b) {
  final aa=RegExp(r'\d+|\D+').allMatches(unicode.nfc(a).toLowerCase()).map((m)=>m[0]!).toList();
  final bb=RegExp(r'\d+|\D+').allMatches(unicode.nfc(b).toLowerCase()).map((m)=>m[0]!).toList();
  for(var i=0;i<aa.length && i<bb.length;i++) {
    var x=aa[i],y=bb[i]; int c;
    if(RegExp(r'^\d').hasMatch(x)&&RegExp(r'^\d').hasMatch(y)) {
      x=x.replaceFirst(RegExp(r'^0+(?=\d)'), '');y=y.replaceFirst(RegExp(r'^0+(?=\d)'), '');
      c=x.length.compareTo(y.length); if(c==0)c=x.compareTo(y);
    } else {c=x.compareTo(y);}
    if(c!=0)return c;
  }
  return aa.length.compareTo(bb.length);
}
bool isWideDimensions(num width,num height)=>height>0 && width>height;
bool isSoloIndex(int index,{bool firstSingle=false,Set<int> soloPages=const {}}){
  if(index<0)return false;
  final toggled=soloPages.contains(index);
  return index==0?firstSingle!=toggled:toggled;
}
int spreadCount(int index,List<bool> wide,bool doublePage,{bool firstSingle=false,Set<int> soloPages=const {}}) =>
  doublePage && index>=0 && index<wide.length && !isSoloIndex(index,firstSingle:firstSingle,soloPages:soloPages) && !wide[index] && index+1<wide.length && !wide[index+1]?2:1;
int nextPage(int index,List<bool> wide,bool doublePage,{bool firstSingle=false,Set<int> soloPages=const {}})=>index+spreadCount(index,wide,doublePage,firstSingle:firstSingle,soloPages:soloPages);
int previousPage(int index,List<bool> wide,bool doublePage,{bool firstSingle=false,Set<int> soloPages=const {}}) {
  if(index<=0)return 0;
  if(!doublePage)return index-1;
  // Reconstruct canonical spreads so backward navigation never skips a
  // single cover, shifted solo page, or isolated portrait before a wide page.
  var previous=0,current=0;
  while(current<index){previous=current;current=nextPage(current,wide,true,firstSingle:firstSingle,soloPages:soloPages);}
  return previous;
}

class FinishedFolderGroup {
  final List<String> folder;
  final String name;
  final String? parentLabel;
  final List<Book> books;
  final Book coverBook;

  const FinishedFolderGroup({
    required this.folder,
    required this.name,
    required this.parentLabel,
    required this.books,
    required this.coverBook,
  });
}

class FinishedViewData {
  final List<FinishedFolderGroup> folders;
  final List<Book> rootBooks;

  const FinishedViewData({
    required this.folders,
    required this.rootBooks,
  });
}

FinishedViewData computeFinishedView(List<Book> books, [String rawQuery = '']) {
  final q = unicode.nfc(rawQuery).toLowerCase();
  final byFolder = <String, List<Book>>{};
  final rootBooks = <Book>[];

  for (final b in books) {
    if (b.folder.isEmpty) {
      if (b.finished &&
          (q.isEmpty || unicode.nfc(b.title).toLowerCase().contains(q))) {
        rootBooks.add(b);
      }
      continue;
    }
    byFolder.putIfAbsent(jsonEncode(b.folder), () => []).add(b);
  }

  final folders = <FinishedFolderGroup>[];
  for (final items in byFolder.values) {
    if (items.isEmpty || !items.every((b) => b.finished)) continue;
    final sorted = List<Book>.from(items)
      ..sort((a, b) => compareKoreanNatural(a.title, b.title));
    final folder = sorted.first.folder;
    if (q.isNotEmpty) {
      final hay = unicode
          .nfc([...folder, ...sorted.map((b) => b.title)].join('/'))
          .toLowerCase();
      if (!hay.contains(q)) continue;
    }
    final coverBook = sorted.firstWhere(
      (b) =>
          b.available &&
          (b.kind == 'archive' || b.kind == 'folder' || b.kind == 'epub'),
      orElse: () => sorted.firstWhere(
        (b) => b.kind == 'archive' || b.kind == 'folder' || b.kind == 'epub',
        orElse: () => sorted.first,
      ),
    );
    folders.add(
      FinishedFolderGroup(
        folder: folder,
        name: folder.last,
        parentLabel:
            folder.length > 1 ? folder.sublist(0, folder.length - 1).join(' / ') : null,
        books: sorted,
        coverBook: coverBook,
      ),
    );
  }

  folders.sort((a, b) {
    final nameCmp = compareKoreanNatural(a.name, b.name);
    if (nameCmp != 0) return nameCmp;
    return compareKoreanNatural(a.parentLabel ?? '', b.parentLabel ?? '');
  });
  rootBooks.sort((a, b) => compareKoreanNatural(a.title, b.title));

  return FinishedViewData(folders: folders, rootBooks: rootBooks);
}

