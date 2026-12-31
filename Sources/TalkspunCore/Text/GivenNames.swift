/// A conservative supplement to the system dictionary. Each space starts a distinct name.
/// Spellings separated by a slash share a pronunciation, including its vowels. A broad
/// consonant match alone must never turn one of these names into another.
enum GivenNames {
    static let spelling: [String: String] = {
        let names = """
            aakash/akash aaliyah aamir aanya aarav/arav aarohi aaron aarti/arti aarush aarushi abby abhay abhi
            abhijit/abhijeet abhinav abhinaya abhishek abigail/abagail abir abraham adam adarsh adeline adi adit
            aditi/adithi aditya/aaditya/adithya adrian adriana advait advaith advik adya afreen agata agatha agnes ahana
            ahmed/ahmad aidan/aiden aisha/ayesha ajay akanksha akhil akhila akshara akshat akshay alan/allan alana
            alayna albert alec aleena alejandra alejandro alena alex alexa alexander alexandra alexis alfred alia alice
            alicia alina alisa alisha alison/allison allen allyson alysa alyson alyssa amaan amalia aman amanda amar
            amber ameera amelia amelie amira amit amita amitabh amman amol amrit amrita amy anaaya anand ananda anandita
            ananya anaya andre andrea andreas andrei andres andrew andrey andy aneesha angela angelina anika aniket
            aniketh anil/aneel anish anisha anita/anitha/aneeta anjali anjula ankit ankita ankush anna annabel anne
            annette annie anthony anton antonio anu anup/anoop anurag anushka anwar anya aparna april aprilyn aria
            ariana arjan arjun/arjoon arjunabh arnav arnold aron arpita arthur arun aruna arushi arya aryan aryn asha
            ashish ashlee ashley ashna ashwin ashwini asif asna atul audrey austin ava avani avantika avery avinash
            ayaan ayan ayana aysha ayush ayushi azhar babita bailey bala balaji barbara barry bastian baylee beatrice
            becky bella ben benjamin/benjamen benny benoy berta bertha beth bethany bette bettie betty bhanu bharat
            bhaskar bhavesh bhavin bhavna/bhavana bhavya bhuvan bhuvana bill billy bina blair blake bob bobby brad
            braden branden brandon brayden breanna brenda brendan brenden brendon brenna brent brian/bryan briana
            brianna brianne britney brittany brittney brooke bruce bryanna bryant bryon caitlin caitlyn caleb callie
            calvin cameron camila camilla camille candace candice carina carl carla carlie carlo carlos carly carmen
            carol carolin carolina caroline/karoline carolyn carrie cassandra
            catherine/katherine/kathryn/katharine/catharine/kathrine/cathrine cathleen cathy cayden chad chandan chandra
            charan charles charlie charlotte charu charvi cheryl chetan chirag chloe chris christa christi
            christian/kristian christie christina christine christopher christy ciara cierra cindy claire clara claud
            claude claudette claudia claudio clyde colin connor corina corinne craig crista crystal curtis cynthia
            dahlia dale dalia damian damien dan dana danelle danica daniel/danial/daniyal daniela daniele danielle danny
            danyel darin darrel darrell darren darrin darryl darshan dave david dawn dean deborah deepa deepak/dipak
            deepika deepti delia delilah denise dennis dev deva devaki devansh devika devin devon dhriti dhruv diana
            diane dilip dillan dillon dina dinesh dipti divya/diviya divyansh diya diyaansh dmitri dmitry
            dominic/domenic dominique don donald donna doreen dorian dorothy douglas duncan dunkan durga dylan edith
            edward eesha/isha ekta elaina elaine eleanor/elenor elena eli eliana elijah elina elisa elise eliza
            elizabeth ella ellen ellie elliot elsie emanuel emery emile emilia emilie emilio emily emma emmanuel emory
            eric/erik erica erin esha esteban esther ethan eva evelyn everly faith farah farhan farheen farooq fatema
            fatima felix fernanda fernando feroz filip fiona firoz florence franca frances francesca francis francisco
            franco frank freda freya frida frieda gabriel gabriella/gabriela gail ganesh garret garrett garry gaurang
            gaurav gautam gavin gayathri gayatri geeta/gita geetha george georgia gerard gerrard gerry gianna gina
            giulia gopal govind grace greg gulshan gurdeep gurpreet hailey haley hallie hameed hamid hannah/hanna harald
            hari haris harish harold haroon harris harry harsh harsha harshit harshita/harshitha harun hasan/hassan
            hasina hayley hazan hazel heather hedi heidi helen helena helene hellen hema hemant hemanth henri henry
            himanshi himanshu hitesh hollie holly hrithik hritik hugh husain/hussain hussein ian imran inder indu irene
            isaac isabel isabella ishaan ishan ishita ishwar isobel jack jackson jacob jaden jahnavi/janhvi jai jamal
            jameel james jamie jamil jan jana jane janet janie janna jared jarod jarrod jasmine jason jatin javed javid
            jay jaya jayant jayanth jayden jayne jeanne jeannie jeff jeffrey jenna jennie jennifer jenny jeremy jessica
            jim joan joann joanna joanne jocelyn jodi jodie joe joel johanna john jon jonas jonathan jordan jose joselyn
            joseph josephine josh joshua joy judith judy jules julia julian juliana julie juliet juliette justin justine
            jyothi jyoti kabir kaden kailash kaitlin kaitlyn kajal kajol kallie kalpana kalyan kalyani kamal kamala
            kamila kamran kanika kaori karan kareem kareena karen karim karin karina karishma karla karly karolina
            karthika kartik/karthik kartikeya karun karuna kassandra kate kathi kathleen kathy katie katrina kaushal
            kaveri/kavery kavita/kavitha kavya/kaviya kayla kaylee keira keith kelley kellie kelly kenneth keshav ketan
            kevin khloe khushal khushi kiera kieran kim kira kiran kirana kirsten kirstin kirti kishan kishore komal
            kripa krishna krista kristin kristina kristine kristy kriti kritika krupa kruti krystal kuldeep kunal kundan
            kurtis kush kylie laila lakshmi/laxmi lalit lalita lalitha landon lara laura lauren layla leela leena leila
            lennard leo leon leona leonard lesley leslie liam lianne lily linda linden linnea lisa logan london lora
            louis louisa louise lucas lucy luisa lukas lukasz luke lynda lyndon madeline/madeleine madhav madhavi madhu
            madhura madhuri magdalene mahdi mahesh mahima mahmoud maia makayla malika mallika mallory manasa manasi
            manav manish manisha manjari manjiri manoj manojit mansoor mansur mara marc marcel marcella marcelle marcelo
            marco marcus margaret marge margie margo maria mariah mariam marianne marie marina mario marisa marissa
            mariya marja mark marla marlena marlene marlon marshall marta marten martha martin martina martine mary
            marya maryam mateo mathias matias matt matteo matthew matthias maura max maxwell may maya mayuri meena
            meenakshi meenal meenu meera/miera megan megha mehdi mehmood melanie melissa mia micah michael michelle
            mihir mikael mikayla mike mikhail mina minakshi minal mira miraan miriam mitali mithali mohamed mohammed
            mohan mohana mohini mohit moira molly monika/monica morton mrinal mrunal muhammad mukesh munish myra myriam
            mythili nadeem nadim nadine naina namrata namratha nancy nandini nandita naoki naoko narayan naresh naseer
            nasir natalia natalie nataliya natalya nathan nathaniel/nathanael naveen/navin nayan nayna neel/neil neela
            neelima neeraj neeta neetu neha nehal nicholas/nicolas nicola nicole nikhil/nikil nikhila nikhita nikita
            nikola nila nilay nilesh nimisha nina niraj nisha nishant nishanth nita nithya nitin nitya noah nora nupur
            oliver olivia om omkar oscar pallavi pankaj pari parth parul parvathi parvati parveen patrick patti patty
            paul paula paulo pavan/pawan pavithra pavitra peter petra phil philip/phillip phoebe pietro pooja/puja
            poonam prachi pradeep pramod pranati pranav pranavi pranay pranita pranitha prashant prashanth
            pratik/prateek pravin/praveen prayag preethi preeti/priti prem prerana prerna prina priya/preeya priyal
            priyam priyanka priyanshi priyanshu punam puneet punit quentin quinton rachel radha raheem rahil rahim
            rahman rahul raj raja rajan rajat rajendra rajesh rajiv/rajeev rakesh rakhi rakul ram raman ramesh ramona
            ranbir randi randy rani ranjit ranjith ranveer rasheed rashi rashid rashmi ratan ratna raul ravi ravindra
            raymond rebecca reena/rina rehan rehana rekha rena rene renee resham reshma reuben revathi revati reynaldo
            rhea rhonda ria rianna richard rihana rihanna riley rishab/rishabh rishi ritu riya robert robin robyn rohan
            rohana rohin rohit rohith roman romana ronald ronaldo ronan ronda roopa rose roshan rowan ruben rubin rucha
            ruhan rupesh ruth ryan sabrina sachin saeed sagar sahana sahil sai saina saira saket saketh sakshi saleem
            salim salma salman saloni sam samantha sameena sameer/samir sameera samina samira samit samuel sana sanaya
            sandeep sandhya sangeeta sangeetha sangita sania saniya sanjana sanjay sanjeev sanjiv santosh sara sarah
            sarika sarita saritha sasha sathish satish saumya saurabh saurav savita savitha sayeed scott sean
            sebastian/sebastien seema selma sera sergei sergey sergio shaan shaheed shahid shaila shaili shakeel shakil
            shalini shane shankar shanthi shanti sharada shashank shashi shaun shauna shavon shay shayna shayne shaz
            shaza shelley shelly shiv shiva shivam shivani shlok shraddha shradha shreya/shreeya shreyas shreyash shri
            shriya shruthi shruti shweta shwetha siddhant siddharth/sidharth/siddarth/siddhart/sidhart siddhartha sidhu
            sidney sierra silvia simar simon simone simran siobhan smita smitha sneha sofia/sophia sofie sohail sonal
            sonali sonia/sonya sophie soumya sourabh sourav sri srikant srikanth sruthi stefan stefanie stefano steffen
            stephanie stephen/steven stevan steve sudha sudheer sudhir sujata sujatha sujit sujith sulaiman suleman
            suman sumana sumit sunil sunita sunitha suraj suresh suresha susan sushant sushanth susheel sushil svein
            sven swathi swati sweta swetha sydney sylvia sylvie taher tahir takashi takeshi talia tanay tania tanmay
            tanmayi tanvi/tanvee tanya tara tatiana tatyana taylor tej teresa terra terrell terri terry thalia theo
            theodore/theadore thomas tim timothy tom tomas tomasz tonya tracy tripti trupti tushar tyrell uday udaya uma
            vaibhav valerie/valarie vanita varsha varun vasant vasanth ved vedant vedanth veena verna veronica veronika
            victor victoria vijay vijaya vikas vikash vikram/vikrum vikrant viktor vinay vinaya vincent vineet vineeta
            vineeth vinita vinod violet vipul vishal vishnu vivek wanda waseem wasim wesley william yaseen yash yasin
            yasmin yasmine younis yousef yousuf yulia yunus yusuf zach zachary/zackary zahid zahra zaid zane zara zayn
            zehra zoe zoya
            """
        var result: [String: String] = [:]
        for group in names.split(whereSeparator: \.isWhitespace) {
            for spelling in group.split(separator: "/") { result[String(spelling)] = String(group) }
        }
        return result
    }()

    // A surname can be saved on its own. Full names are compared part by part.
    static let surnames = Set("""
        adams addams agarwal aggarwal agrawal andersen anderson ansari ansary arora bailey banerjee banerji bayley
        bennet bennett bhandari bhandary bhat bhati bhatia bhatt brown browne carlsen carlson chabra chan chatterjee
        chatterji chaudhari chaudhary chauhan chen chhabra choudhary choudhury chouhan christensen christenson
        christiansen clark clarke cline coffman datta davies davis desai dhillon dhilon doshi dube dubey dutta ericson
        ericsson eriksen erikson forster foster freedman friedman gaekwad gaikwad ganguli ganguly gonzales gonzalez
        goyal green greene gupta guptha hansen hanson hoffman hoffmann hofmann hossain hossein huffman jadav jadhav
        jensen jenson johnson johnston johnstone jonson kadam kamat kamath karlsson kauffman kaufman khanna kim kline
        krishnamurthy krishnamurti kulkarni larsen larson lindberg lindbergh lopes lopez malik mallik mayer mayers
        mehta meyer meyers mishra misra mital mittal mukerji mukherjee mukherji mullick myers naidu naik nair nayar
        nayudu nayyar nelson nielsen nilsson olsen olson pande pandey pandya parmar patel paterson patil patterson
        peres perez petersen peterson philips phillips pillai pillay quraishi qureshi rai ramires rao rathor rathore
        reddi reddy rivera rodrigues rodriguez roy saito salunke salunkhe sato schultz schultze sethi sethia shah
        shaik shaikh sheikh shetty shinde shrivastava shukla siddiqi siddiqui sidhu simmons simons singal singh
        singhal smith snider snyder sodhi srivastava stephens stephenson stevens stevenson subramaniam subramanyam
        talwar tandon tewari thakkar thakker thakur tiwari torres torrez venkataraman venkatraman vishwakarma
        viswakarma wagner wegner zhang zheng
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
