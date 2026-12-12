class User {
  final String id;
  final String username;
  final String? email;
  final bool isAdmin;

  User({
    required this.id,
    required this.username,
    this.email,
    this.isAdmin = false,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'] as String,
      username: json['username'] as String,
      email: json['email'] as String?,
      isAdmin: json['is_admin'] == true || json['is_admin'] == 1,
    );
  }
}

class Novel {
  final String id;
  final String userId;
  final String title;
  final String description;
  final String? coverUrl;
  final String genre;
  final String status;
  final int writingTimeSeconds;
  final String createdAt;
  final String updatedAt;
  final int chapterCount;
  final int totalWords;

  Novel({
    required this.id,
    required this.userId,
    required this.title,
    required this.description,
    this.coverUrl,
    required this.genre,
    required this.status,
    this.writingTimeSeconds = 0,
    required this.createdAt,
    required this.updatedAt,
    this.chapterCount = 0,
    this.totalWords = 0,
  });

  factory Novel.fromJson(Map<String, dynamic> json) {
    return Novel(
      id: json['id'] as String,
      userId: (json['user_id'] ?? '') as String,
      title: (json['title'] ?? '') as String,
      description: (json['description'] ?? '') as String,
      coverUrl: json['cover_url'] as String?,
      genre: (json['genre'] ?? 'General') as String,
      status: (json['status'] ?? 'Draft') as String,
      writingTimeSeconds: (json['writing_time_seconds'] as num?)?.toInt() ?? 0,
      createdAt: (json['created_at'] ?? '') as String,
      updatedAt: (json['updated_at'] ?? '') as String,
      chapterCount: (json['chapter_count'] ?? 0) as int,
      totalWords: (json['total_words'] ?? 0) as int,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'user_id': userId,
        'title': title,
        'description': description,
        'cover_url': coverUrl,
        'genre': genre,
        'status': status,
        'writing_time_seconds': writingTimeSeconds,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'chapter_count': chapterCount,
        'total_words': totalWords,
      };
}

class Chapter {
  final String id;
  final String novelId;
  final String title;
  final String content;
  final int position;
  final int wordCount;
  final String createdAt;
  final String updatedAt;

  Chapter({
    required this.id,
    required this.novelId,
    required this.title,
    required this.content,
    required this.position,
    required this.wordCount,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Chapter.fromJson(Map<String, dynamic> json) {
    return Chapter(
      id: json['id'] as String,
      novelId: (json['novel_id'] ?? '') as String,
      title: (json['title'] ?? '') as String,
      content: (json['content'] ?? '') as String,
      position: (json['position'] ?? 1) as int,
      wordCount: (json['word_count'] ?? 0) as int,
      createdAt: (json['created_at'] ?? '') as String,
      updatedAt: (json['updated_at'] ?? '') as String,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'novel_id': novelId,
        'title': title,
        'content': content,
        'position': position,
        'word_count': wordCount,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };
}

class Character {
  final String id;
  final String novelId;
  final String name;
  final String description;
  final String personality;
  final String background;
  final String additionalData;

  Character({
    required this.id,
    required this.novelId,
    required this.name,
    required this.description,
    required this.personality,
    required this.background,
    required this.additionalData,
  });

  factory Character.fromJson(Map<String, dynamic> json) {
    return Character(
      id: json['id'] as String,
      novelId: (json['novel_id'] ?? '') as String,
      name: (json['name'] ?? '') as String,
      description: (json['description'] ?? '') as String,
      personality: (json['personality'] ?? '') as String,
      background: (json['background'] ?? '') as String,
      additionalData: (json['additional_data'] ?? '') as String,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'novel_id': novelId,
        'name': name,
        'description': description,
        'personality': personality,
        'background': background,
        'additional_data': additionalData,
      };
}

class WorldbuildingEntry {
  final String id;
  final String novelId;
  final String title;
  final String category;
  final String content;

  WorldbuildingEntry({
    required this.id,
    required this.novelId,
    required this.title,
    required this.category,
    required this.content,
  });

  factory WorldbuildingEntry.fromJson(Map<String, dynamic> json) {
    return WorldbuildingEntry(
      id: json['id'] as String,
      novelId: (json['novel_id'] ?? '') as String,
      title: (json['title'] ?? '') as String,
      category: (json['category'] ?? 'General') as String,
      content: (json['content'] ?? '') as String,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'novel_id': novelId,
        'title': title,
        'category': category,
        'content': content,
      };
}

class Note {
  final String id;
  final String novelId;
  final String title;
  final String content;
  final String updatedAt;

  Note({
    required this.id,
    required this.novelId,
    required this.title,
    required this.content,
    required this.updatedAt,
  });

  factory Note.fromJson(Map<String, dynamic> json) {
    return Note(
      id: json['id'] as String,
      novelId: (json['novel_id'] ?? '') as String,
      title: (json['title'] ?? '') as String,
      content: (json['content'] ?? '') as String,
      updatedAt: (json['updated_at'] ?? '') as String,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'novel_id': novelId,
        'title': title,
        'content': content,
        'updated_at': updatedAt,
      };
}

