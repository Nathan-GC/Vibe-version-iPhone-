/// « 4:05 » : durée d'un titre ou d'une vidéo.
String clock(Duration duration) => '${duration.inMinutes}:${'${duration.inSeconds % 60}'.padLeft(2, '0')}';
