/// « 1 titre », « 3 titres renommés » : en français, le pluriel commence à deux.
/// [words] : au singulier, chaque mot prenant un « s ».
String countOf(int count, String words) => '$count ${count < 2 ? words : '${words.replaceAll(' ', 's ')}s'}';
