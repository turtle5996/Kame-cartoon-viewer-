import 'dart:convert';
import 'cp949_table.dart';
String decodeBookText(List<int> bytes) {
  if(bytes.length>=2 && ((bytes[0]==255 && bytes[1]==254)||(bytes[0]==254 && bytes[1]==255))) {
    final le=bytes[0]==255;final units=<int>[];
    for(var i=2;i+1<bytes.length;i+=2){units.add(le?bytes[i]|bytes[i+1]<<8:bytes[i]<<8|bytes[i+1]);}
    if(bytes.length.isOdd)units.add(0xfffd);
    return String.fromCharCodes(units);
  }
  try{return utf8.decode(bytes);}on FormatException {
    final chars=<int>[];
    for(var i=0;i<bytes.length;i++){
      if(bytes[i]<128){chars.add(bytes[i]);continue;}
      final code=i+1<bytes.length?cp949Table[bytes[i]<<8|bytes[i+1]]:null;
      chars.add(code??0xfffd);if(code!=null)i++;
    }
    return String.fromCharCodes(chars);
  }
}
