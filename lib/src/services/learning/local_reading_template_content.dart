part of 'local_reading_template.dart';

// The meanings here identify the senses used in the authored passages.
const _targetMeanings = {
  'en': {
    'platform':
        r'站台|月台|platform at a station|train platform(?: beside the tracks)?|where people board a train',
    'delay': r'延误|延誤|延迟|延遲|later than planned|postponement|a late departure',
    'announce':
        r'宣布|通知|公告|make (?:something|an event) (?:public|known publicly)|inform people',
  },
  'ja': {
    '駅': r'车站|車站|火车站|火車站|railway station|train station|鉄道の駅',
    '切符': r'车票|車票|乘车票|乘車票|train ticket|ticket|乗車券',
  },
  'zh': {
    '站台':
        r'乘车的地方|列车停靠的地方|火车站的月台|railway platform|train platform|platform at a station',
    '晚点': r'比预定时间迟|晚于预定时间|列车延误|to be late|to run late|to be delayed',
  },
};

final _scenes = {
  'en': {
    ReadingGenre.story: const _ReadingScene(
      title: 'Mia changes platforms',
      opening: (
        'Mia was about to board when she heard the staff announce a delay. She checked the board and saw that her train would leave from a different platform. She picked up her bag and walked to platform four.',
        '米娅正要上车，听到工作人员宣布列车晚点。她查看显示屏，发现自己的列车会改从另一个站台出发。她拿起包，走向四号站台。',
      ),
      standard: (
        'Her brother was waiting by the entrance, so Mia sent him the new platform number.',
        '她哥哥还在入口处等候，米娅就把新站台的号码发给了他。',
      ),
      advanced: (
        'Another train was already at platform four, but Mia noticed that its number differed from the number on her ticket. Instead of boarding, she asked a member of staff and learned that her train would arrive after the first one left.',
        '四号站台上已经停着另一趟列车，但米娅发现车次和车票上的不同。她没有上车，而是询问了工作人员，得知自己的列车会在前一趟驶离后进站。',
      ),
      question: ReadingQuestion(
        'Why did Mia walk to platform four?',
        'Her train was leaving from a different platform.',
        0,
      ),
      challenge: (
        'What kept Mia from boarding the wrong train?',
        'She checked the number on her ticket and asked a member of staff.',
      ),
    ),
    ReadingGenre.practical: _ReadingScene(
      title: 'Train service update',
      opening: (
        'We regret to announce a delay to the 9:10 train.',
        '很抱歉，9:10 的列车晚点了。',
      ),
      openingDetails: const [
        ('Please wait on platform four.', '请在四号站台等候。'),
        ('The next update will be at 9:25.', '下一次通知将在 9:25 发布。'),
      ],
      standard: (
        'A member of staff at the far end of the platform can help passengers who need a step-free route.',
        '需要无台阶通道的旅客可向站台远端的工作人员求助。',
      ),
      advanced: (
        'If the delay causes you to miss a connecting train, keep your original ticket and go to the service desk. Staff will confirm whether your ticket is valid on the next service before you board.',
        '如果晚点导致您错过换乘列车，请保留原车票并前往服务台。上车前，工作人员会确认您的车票是否能用于下一趟列车。',
      ),
      question: ReadingQuestion.withAdditionalEvidence(
        'Where should passengers wait, and when is the next update?',
        'Wait on platform four. The next update is at 9:25.',
        1,
        const [2],
      ),
      challenge: (
        'Where should passengers go if they miss their connection?',
        'They should keep their original ticket and go to the service desk.',
      ),
    ),
    ReadingGenre.email: const _ReadingScene(
      title: 'Meet me at the station',
      opening: (
        'Hi Lee, it’s Sam. There is a delay on my train. Can we meet at the ticket office at 9:30? It is next to platform four, where the staff announce any changes.',
        '李，你好，我是山姆。我坐的列车晚点了。我们能在 9:30 到售票处碰面吗？售票处在四号站台旁，工作人员会在站台上播报变更。',
      ),
      standard: (
        'The café opposite the ticket office has seats if you arrive early.',
        '如果你早到了，售票处对面的咖啡馆有座位。',
      ),
      advanced: (
        'If the ticket office closes before I get there, please wait by the main entrance instead. I can reach the entrance from any platform, so there is no need to go through the gates again.',
        '如果我到之前售票处已经关了，请改在主入口等我。我从任何站台都能到主入口，你不用再过闸机。',
      ),
      question: ReadingQuestion(
        'Where and when should Lee meet Sam?',
        'At the ticket office at 9:30.',
        0,
      ),
      challenge: (
        'Where should Lee wait if the ticket office is closed?',
        'By the main entrance.',
      ),
    ),
    ReadingGenre.instructions: const _ReadingScene(
      title: 'Finding your train',
      opening: (
        'Check the departure board for a delay. Find your train number on the board before you go to the platform listed next to it. Keep your ticket ready. Staff will announce changes at the gate.',
        '先查看出发显示屏，确认列车是否晚点。找到车次后，再去该车次旁标明的站台。请提前准备好车票。工作人员会在检票口通知变更。',
      ),
      standard: (
        'Use the sign above the stairs to find the entrance to your platform.',
        '根据楼梯上方的标牌找到站台入口。',
      ),
      advanced: (
        'Two trains may have the same destination, so compare their numbers instead of relying on the city name alone. If the number on the display does not match your ticket, ask at the desk before passing the gate.',
        '两趟列车可能开往同一目的地，因此请核对车次，不要只看城市名称。如果屏幕上的车次与车票不符，请在进闸前去服务台询问。',
      ),
      question: ReadingQuestion(
        'What should you check before going to the platform?',
        'Look up your train number on the departure board.',
        0,
      ),
      challenge: (
        'How can you distinguish two trains to the same city?',
        'Compare the train numbers with the number on your ticket.',
      ),
    ),
  },
  'ja': const {
    ReadingGenre.story: _ReadingScene(
      title: '駅で見つけた切符',
      opening: (
        'ユウは駅で切符を落としました。改札で困っていると、係の人が切符を届けてくれました。ユウはお礼を言って電車に乗りました。',
        '小优在车站丢了车票。正在检票口发愁时，工作人员把车票送了过来。小优道谢后上了车。',
      ),
      standard: ('電車に乗ってから、ユウは切符をかばんの内ポケットにしまいました。', '上车后，小优把车票放进了包的内袋。'),
      advanced: (
        '実は、切符を拾ったのは係の人ではなく、ユウの後ろに並んでいた乗客でした。その人がすぐ窓口に届けたので、ユウは出発に間に合いました。',
        '其实，捡到车票的不是工作人员，而是排在小优后面的旅客。那位旅客立刻把票送到了窗口，小优才赶上了车。',
      ),
      question: ReadingQuestion(
        'ユウはどうして電車に乗ることができましたか。',
        '係の人が切符を届けてくれたからです。',
        0,
      ),
      challenge: ('切符を最初に拾ったのは誰ですか。', 'ユウの後ろに並んでいた乗客です。'),
    ),
    ReadingGenre.practical: _ReadingScene(
      title: '駅の窓口からのお知らせ',
      opening: (
        'この駅では、午後八時に切符の窓口が閉まります。午後八時以降は、入口の券売機で切符を買ってください。券売機は東口のそばにあります。',
        '本站售票窗口晚上八点关闭。八点以后，请在入口处的自动售票机购票。售票机在东口旁。',
      ),
      standard: ('券売機では現金と交通系ICカードが使えます。', '自动售票机可以使用现金和交通 IC 卡。'),
      advanced: (
        '券売機で切符を買えない場合は、改札横の呼び出しボタンを押してください。窓口は閉まっていますが、係の人が改札まで来て案内します。',
        '如果无法用售票机购票，请按闸机旁的呼叫按钮。虽然窗口已经关闭，工作人员仍会到闸机处提供指引。',
      ),
      question: ReadingQuestion('午後八時以降、切符はどこで買いますか。', '東口のそばの券売機です。', 0),
      challenge: ('券売機が使えない場合は何をしますか。', '改札横の呼び出しボタンを押します。'),
    ),
    ReadingGenre.email: _ReadingScene(
      title: '駅で待ち合わせ',
      opening: (
        'ミキさん、明日は十時に駅の東口で会いましょう。私が二人分の切符を買っておきます。着いたら、東口の時計の下で待っていてください。',
        '美纪，明天十点在车站东口见吧。我会提前买好我们两人的车票。到了请在东口的钟下面等我。',
      ),
      standard: (
        '駅には時計がいくつかありますが、待ち合わせるのは外にある大きな時計です。',
        '车站里有好几座钟，我们在室外的大钟下面见。',
      ),
      advanced: (
        '雨が強ければ、外の時計の下ではなく、東口を入ってすぐの売店で待ち合わせましょう。私が遅れても、切符を買い直さないでください。',
        '如果雨很大，就改在进东口后紧邻入口的小店见面，不用在室外的钟下等。即使我迟到，你也不用另买车票。',
      ),
      question: ReadingQuestion('明日は何時にどこで会いますか。', '十時に駅の東口で会います。', 0),
      challenge: ('雨が強いときはどこで会いますか。', '東口を入ってすぐの売店です。'),
    ),
    ReadingGenre.instructions: _ReadingScene(
      title: '駅から電車に乗る',
      opening: (
        '駅に着いたら、入口の券売機で切符を買ってください。切符を改札に通します。電車を降りるまで切符を持っていてください。',
        '到车站后，请在入口的自动售票机买票。将车票插入闸机。下车前请一直保留车票。',
      ),
      standard: ('改札を通ったら、案内板で乗る電車の番線を確認してください。', '过闸后，请在指示牌上确认要乘坐的列车停靠的站台。'),
      advanced: (
        '改札を通した切符は、反対側から出てきます。降りた駅でも切符が必要なので、改札を離れる前に必ず受け取ってください。',
        '插入闸机的车票会从另一端吐出。出站时也需要车票，所以离开闸机前请务必取回。',
      ),
      question: ReadingQuestion('切符はどこで買いますか。', '入口の券売機で買います。', 0),
      challenge: ('改札を離れる前に何をしますか。', '反対側から出てきた切符を受け取ります。'),
    ),
  },
  'zh': const {
    ReadingGenre.story: _ReadingScene(
      title: '换到三号站台',
      opening: (
        '小林到车站时，广播说列车晚点了。她看了显示屏，发现列车改到三号站台发车。她给朋友发了消息，两人到三号站台会合。',
        'When Lin got to the station, an announcement said her train was running late. She checked the display and saw that it would now leave from platform three. She messaged her friend and they met at platform three.',
      ),
      standard: (
        '朋友原本已经到了二号站台，收到消息后才走过来。',
        'Her friend had already reached platform two and came over after receiving her message.',
      ),
      advanced: (
        '三号站台先来了一趟开往同一城市的列车。小林对照车票核对车次，发现眼前这趟并不是他们要坐的车。',
        'Another train to the same city arrived first at platform three. Lin checked the train number against her ticket and saw that it was a different train.',
      ),
      question: ReadingQuestion('小林和朋友最后在哪儿碰面？', '在三号站台。', 0),
      challenge: ('小林怎样发现先到的列车不是他们要坐的车？', '她用车票核对了车次。'),
    ),
    ReadingGenre.practical: _ReadingScene(
      title: '列车晚点通知',
      opening: (
        '开往青河的九点十分列车晚点了。请在三号站台等候。下一次广播将在九点半播出。',
        'The 9:10 train to Qinghe is running late. Please wait at platform three. The next announcement will be at 9:30.',
      ),
      standard: (
        '需要无台阶通道的旅客可以到站台尽头找工作人员。',
        'Passengers who need a step-free route can ask the staff at the far end of the platform.',
      ),
      advanced: (
        '如果晚点会影响换乘，请带着原车票到一楼服务台。如果需要改签，工作人员会先确认下一趟车是否还有座位。',
        'If the delay affects your connection, take your original ticket to the service desk on the first floor. If you need to change your booking, staff will first check whether the next train has seats available.',
      ),
      question: ReadingQuestion('旅客应在哪里等候？', '在三号站台。', 0),
      challenge: ('如果晚点影响换乘，旅客要带什么去哪里？', '带原车票到一楼服务台。'),
    ),
    ReadingGenre.email: _ReadingScene(
      title: '改在东门碰面',
      opening: (
        '小周，你好！我的列车晚点了，九点半才能到。请在车站东门等我，不用来站台接我。',
        'Hi Zhou! My train is running late and won’t arrive until 9:30. Please wait for me at the station’s east entrance. You don’t need to meet me at the platform.',
      ),
      standard: (
        '东门旁边有一家书店，你先到的话可以在那里坐一会儿。',
        'There is a bookshop next to the east entrance where you can sit if you arrive early.',
      ),
      advanced: (
        '如果东门临时关闭，请改在南门里的问询处等我。我会看出站通道的标牌，直接去南门找你。',
        'If the east entrance is closed, please wait at the information desk inside the south entrance instead. I’ll follow the signs in the exit passage and meet you there.',
      ),
      question: ReadingQuestion('小周应该在车站哪里等？', '在车站东门。', 0),
      challenge: ('如果东门关闭，碰面地点改到哪里？', '南门里的问询处。'),
    ),
    ReadingGenre.instructions: _ReadingScene(
      title: '在车站找对站台',
      opening: (
        '到车站后，先拿出车票核对车次。在显示屏上找到车次，看看列车是否晚点。确认站台号码后，再按标牌走到指定站台。',
        'At the station, first take out your ticket and check the train number. Find that number on the display and see whether the train is delayed. Once you know the platform number, follow the signs to the platform.',
      ),
      standard: (
        '站台入口设在检票口后面，请先准备好车票。',
        'The platform entrance is beyond the ticket gate, so have your ticket ready.',
      ),
      advanced: (
        '如果屏幕显示“站台待定”，先留在候车厅，不要跟着其他旅客离开。等屏幕和广播确认站台后，再去对应的检票口。',
        'If the display says the platform has yet to be announced, stay in the waiting hall instead of following other passengers. Go to the correct gate once the display and announcement confirm the platform.',
      ),
      question: ReadingQuestion('去站台前要在显示屏上查什么？', '查车次、是否晚点以及站台号码。', 0),
      challenge: ('如果站台待定，应该在哪里等？', '先在候车厅等。'),
    ),
  },
};
