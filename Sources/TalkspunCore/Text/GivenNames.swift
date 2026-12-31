/// A conservative supplement to the system dictionary. Each space starts a distinct name.
/// Spellings separated by a slash share a pronunciation, including its vowels. A broad
/// consonant match alone must never turn one of these names into another.
enum GivenNames {
    static let spelling: [String: String] = {
        let names = """
            aakash/akash aaliyah aamir aanya aarav/arav aarohi aaron aarti/arti aarush aarushi abby abhay abhi
            abhijit/abhijeet abhinav abhinaya abhishek abigail/abagail abir abraham adam adarsh adeline adi adit
            aditi/adithi aditta adity aditya/aaditya/adithya adrian adriana advait advaith advik adya afreen agnes ahana
            ahmed/ahmad aidan/aiden aisha/ayesha ajay akanksha akhil akhila akshara akshat akshay alan/allan albert alec
            alex alexa alexander alexandra alexis alfred alia alice alicia alison/allison allen alyssa aman amanda amar
            amber amelia amit amita amitabh amol amrit amrita amy anaaya anand ananda anandita ananya anaya andrea andrew
            andy angela angelina anika anil/aneel anish anisha anita/anitha/aneeta anjali ankit ankita ankush anna annabel anne
            annette annie anthony anton antonio anu anup/anoop anurag anushka anwar aparna april aprilyn aria ariana
            arjun/arjoon arjunabh arnav arnold arpita arthur arun aruna arushi arya aryan asha ashish ashley ashna ashwin
            ashwini asif asna atul audrey austin ava avani avantika avery avinash ayaan ayush ayushi azhar babita bala
            balaji barbara barry bastian beatrice becky bella ben benjamin/benjamen benny benoy beth bethany betty bhanu
            bharat bhaskar bhavesh bhavna/bhavana bhavya bill billy bina blair blake bob bobby brad brandon brenda brent
            bryant brian/bryan brianna brittany brooke bruce bryon caleb calvin cameron carl carla carlos carmen carol carolin
            caroline/karoline carolyn carrie catherine/katherine/kathryn/katharine/catharine/kathrine/cathrine cathy chad
            chandan chandra charan charles charlie charlotte charu charvi cheryl chetan chirag chloe chris
            christian/kristian christina christine christopher cindy claire clara claud claude claudette claudia claudio
            clyde colin connor craig crystal curtis cynthia dale dan dana danelle danica daniel/danial/daniyal daniela
            daniele danielle danny danyel darren darshan dave david dawn dean deborah deepa deepak/dipak deepika delilah
            denise dennis dev deva devaki devansh devika dhriti dhruv diana diane dilip dinesh divya/diviya diya diyaansh
            dominic/domenic dominique don donald donna dorothy douglas durga dylan edith edward eesha/isha ekta
            eleanor/elenor elena eli elijah eliza elizabeth ella ellen ellie elliot emily emma eric/erik erica erin esteban
            esther ethan eva evelyn everly faith farah farhan farooq fatima felix filip fiona florence frances francis frank
            freya gabriel gabriella/gabriela gail ganesh gaurang gaurav gautam gavin gayatri geeta/gita george georgia
            gianna giulia gopal govind grace greg gulshan gurdeep gurpreet hannah/hanna hari harish harry harsh harsha
            harshita/harshitha hasan/hassan hasina hazan hazel heather helen hema hemant henry himanshu hitesh holly hugh
            husain/hussain ian imran inder indu irene isaac isabel isabella ishita ishwar jack jackson jacob jahnavi/janhvi
            jai/jay james jamie jan jane janet jasmine jason jatin jaya jeff jeffrey jennifer jenny jeremy jessica jim joan
            joanna joe joel john jon jonas jonathan jordan jose joseph josephine josh joshua joy judith judy jules julia
            julian juliana julie juliet juliette justin justine jyoti kabir kailash kajal kalpana kalyan kalyani kamal
            kanika karan karen karishma karthika kartik/karthik kartikeya karuna kate katie katrina kaushal kaveri/kavery
            kavita/kavitha kavya/kaviya keith kelly kenneth keshav kevin khushi kieran kim kiran kirana kirti kishan kishore
            komal krishna kriti kritika kuldeep kunal kush kylie lakshmi/laxmi lalit lara laura lauren leela leo leon
            leonard leslie liam lily linda lisa logan lora louis louise lucas lucy luke madeline/madeleine madhav madhavi
            madhu madhuri magdalene mahesh mahima maia mallory manav manish manisha manoj manojit mara marc marco marcus
            margaret maria mariah mariam marianne marie marina mario mariya marja mark marla marshall marten martha martin
            martina martine mary marya matt matthew max maxwell may maya meena meenakshi meenu meera/miera megan megha
            melanie melissa mia micah michael michelle mihir mikael mike mina mira miraan mohan mohit moira molly
            monika/monica morton mukesh munish nadine nancy nandini nandita narayan naresh natalia natalie nathan
            nathaniel/nathanael naveen/navin neel/neil neela neelima neeraj neha nehal nicholas/nicolas nicole nikhil/nikil
            nikhila nikhita nikita nikola nila nilay nilesh nimisha nina niraj nisha nishant nitin noah nora nupur oliver
            olivia om omkar oscar pallavi pankaj pari parth parul patrick paul paula pavan/pawan peter phil philip/phillip
            phoebe pooja/puja poonam prachi pradeep pramod pranav pranavi pranay prashant pratik/prateek pravin/praveen
            prayag preeti/priti prem pria prya prina priya/preeya priyal priyam priyanka rachel radha rahil rahul raj raja rajan
            rajat rajendra rajesh rajiv/rajeev rakesh rakhi rakul ram ramesh ranbir rani ranjit ranveer rashmi raul ravi
            ravindra raymond rebecca reena/rina rekha rhea ria richard riley rishab/rishabh rishi ritu riya robert rohan
            rohana rohin rohit roman ronald ronan roopa rose roshan rowan rucha ruhan rupesh ruth ryan sabrina sachin sagar
            sai saira sakshi salman sam samantha sameer/samir samira samuel sandeep sandhya sanjana sanjay sanjeev santosh
            sara sarah sarika saurabh scott sean sebastian/sebastien seema sera shaan shalini shankar shashank shay shaz
            shaza shiv shiva shivam shivani shlok shreya/shreeya shreyas shriya shruti shweta siddhant
            siddharth/sidharth/siddarth/siddhart/sidhart siddhartha sidhu sidney simar simon simone simran siobhan/shavon
            sneha sofia/sophia sofie sonal sonali sonia/sonya sophie sri stefan stephanie stephen/steven stevan steve sudha
            sudharth sujata suman sumit sunil sunita suraj sures suresh suresha susan sushant swati sydney tanvi/tanvee
            tanya tara taylor tej teresa theo theodore/theadore thomas tim timothy tom tracy tushar uma vaibhav
            valerie/valarie varsha varun ved veena victoria vijay vikas vikram/vikrum vikrant vinay vincent vinod violet
            vipul vishal vishnu vivek wanda wesley william yash yasmin yulia yusuf zach zachary/zackary zaid zara zoe zoya
            """
        var result: [String: String] = [:]
        for group in names.split(whereSeparator: \.isWhitespace) {
            for spelling in group.split(separator: "/") { result[String(spelling)] = String(group) }
        }
        return result
    }()
}
